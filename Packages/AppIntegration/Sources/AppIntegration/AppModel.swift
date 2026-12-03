import AppKit
import ApplicationServices
import BoostEngines
import Darwin
import Foundation
import SystemBridge

/// 앱을 이루는 실제 부품을 만들고 잇는 곳. 앱 타깃은 이것과 `BrightnessController`만 본다. (R6 C1)
///
/// 실제 부품: `DisplayServicesSlider`, `DirectEngineDriver`, `BrightnessKeyTap`, `CoreBrightnessStatusReader`, `TimerScheduler`,
/// 파일 설정, UserDefaults 크래시 표식·직전 밝기 위치·원래 프리셋 ID·메뉴 XDR 선택, 화면 밝기 여유값 읽기(`BuiltInScreenHeadroom`),
/// 긴급 키(`EmergencyHotKey`를 `EmergencyHotKeyModel`이 감싼다, #90), 시스템 알림, SIGTERM·SIGINT.
/// 비공개 API는 SystemBridge 안에서만 부른다(P3). 여기서는 SystemBridge의 공개 타입만 쓴다.
@MainActor
public final class AppModel {
    public static let shared = AppModel()

    public let controller: BrightnessController
    /// 설정 창 "시작" 상자의 "로그인 시 자동 실행". 컨트롤러와 따로 둔다(#84).
    public let loginItem = LoginItemModel(item: SMAppLoginItem())
    /// 설정 창 "진단" 탭과 메뉴의 "부스트에 필요한 기능이 없음" 줄(#101). 컨트롤러와 따로 둔다.
    /// 복사·저장 글 끝의 "앱 상태" 4줄은 컨트롤러와 프리셋 읽기에서 값을 받아 만든다(PR 2).
    public let diagnostics: DiagnosticsModel

    /// 설정 창 "긴급 해제 단축키"와 메뉴의 단축키 표시. 실제 키 등록(`EmergencyHotKey`)은 이 모델이 한다(#90).
    public let emergencyHotKey: EmergencyHotKeyModel
    private let systemEvents: any SystemEventSource = WorkspaceEventSource()
    /// Space·앞 앱 바뀜 기록(#77). 컨트롤러 동작에는 들어가지 않는다.
    private let contextEvents: any ContextEventSource = WorkspaceContextSource()
    private let blackBox: BlackBoxRecorder
    /// 디스패치 신호 소스는 아무도 붙잡지 않으면 해제되어 신호를 받지 못한다. 앱이 끝날 때까지 붙잡아 둔다. (direct-engine-lab과 같다)
    private var signalSources: [any DispatchSourceSignal] = []
    private var hasStarted = false
    private var terminationRequested = false

    private init() {
        var slider: (any SliderAccess)?
        var unavailable: UnavailableReason?
        if let display = builtInDisplayID() {
            do {
                slider = try DisplayServicesSlider(display: display)
            } catch {
                unavailable = .missingSymbol(Self.symbolName(of: error))
                AppLog.controller.error("슬라이더를 만들지 못함: \(String(describing: error), privacy: .public)")
            }
        } else {
            unavailable = .noBuiltInDisplay
        }

        // 프리셋 목록은 시작 때 한 번 읽어 N100 판정에 쓴다(PR 2). 주기 읽기는 없다(NFR-6). 진단 글을 만들 때만 같은 접근으로 다시 읽는다.
        // 접근을 못 만들면(내장 디스플레이 없음, 프레임워크·심볼 없음) 이유 글을 남기고 N100은 기본값, 프리셋 줄은 "읽지 못함"이 된다.
        let presetAccess: (any DisplayPresetAccess)?
        let presetUnreadable: String
        if let display = builtInDisplayID() {
            do {
                presetAccess = try CoreDisplayPresetAccess(display: display)
                presetUnreadable = ""
            } catch {
                presetAccess = nil
                presetUnreadable = String(describing: error)
            }
        } else {
            presetAccess = nil
            presetUnreadable = "내장 디스플레이 없음"
        }
        let presetReading: PresetReading = presetAccess.map { PresetReading.read(from: $0) } ?? .unreadable(presetUnreadable)
        AppLog.controller.notice("프리셋 읽기: \(String(describing: presetReading), privacy: .public)")

        let scheduler = TimerScheduler()
        let sink = LogBlackBoxSink()
        let recorder = BlackBoxRecorder(
            scheduler: scheduler,
            sink: sink,
            makeSource: { LiveBlackBoxSource.make(note: { sink.blackBox("블랙박스 읽기: \($0)") }) }
        )
        blackBox = recorder

        // 저장소 둘은 한 번만 만들어 컨트롤러와 엔진 설정이 같은 것을 쓴다(#104). 설정을 바꿔 엔진을 새로 만들어도 같은 저장소다.
        let presetRestoreStore = UserDefaultsPresetRestoreStore()
        let xdrChoice = UserDefaultsXDRChoiceStore()

        let controller = BrightnessController(
            slider: slider,
            sliderUnavailableReason: unavailable,
            engineFactory: { settings, n100 in
                DirectEngineDriver(configuration: .forApp(settings: settings, n100: n100, presetRestoreStore: presetRestoreStore))
            },
            keyInput: BrightnessKeyTap(),
            statusReader: CoreBrightnessStatusReader(),
            scheduler: scheduler,
            settingsStore: FileSettingsStore.standard(),
            crashMarker: UserDefaultsCrashMarker(),
            osd: BrightnessOSD(),
            // 대화상자 없이 권한만 본다(공개 API). 요청 대화상자는 `BrightnessKeyTap.start()`가 띄운다.
            isAccessibilityTrusted: { AXIsProcessTrusted() },
            blackBox: recorder,
            lastPosition: UserDefaultsLastPositionStore(),
            screenHeadroom: BuiltInScreenHeadroom(),
            presetRestoreStore: presetRestoreStore,
            xdrChoice: xdrChoice,
            presetBasis: N100PresetBasis(reading: presetReading)
        )
        self.controller = controller

        diagnostics = DiagnosticsModel(appState: {
            AppStateReport(
                modelIdentifier: controller.modelIdentifier,
                engineStatus: controller.engineStatus,
                presets: presetAccess.map { PresetSituation.read(from: $0) } ?? .unreadable(presetUnreadable),
                n100: controller.n100
            )
        })

        // 저장된 조합은 컨트롤러가 설정 파일에서 읽어 둔 값이다. 등록은 `start()`에서 한다.
        emergencyHotKey = EmergencyHotKeyModel(
            registrar: EmergencyHotKey(),
            combo: controller.settings.emergencyHotKey,
            save: { [weak controller] in controller?.setEmergencyHotKey($0) },
            onPress: { [weak controller] in controller?.emergencyRelease() }
        )
    }

    private static func symbolName(of error: SliderError) -> String {
        switch error {
        case .frameworkUnavailable: "DisplayServices"
        case .symbolMissing(let symbol), .callFailed(let symbol, _): symbol
        case .invalidValue: "DisplayServices"
        }
    }

    // MARK: - 시작

    /// 앱이 뜨면 부른다. 시작 순서(지시 10번)의 뒷부분: 컨트롤러 시작(자동 밝기·probe → 표식 → 키 탭) → 진단 확인 → 긴급 키 등록.
    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        installSignalHandlers()

        controller.start()

        // 시작 때 한 번 확인한다. 부스트에 필요한 이름이 없으면 메뉴가 알린다(#101). 화면 밝기는 바꾸지 않는다.
        diagnostics.refresh()

        systemEvents.onEvent = { [weak controller] event in controller?.handle(event) }
        systemEvents.start()

        contextEvents.onEvent = { [blackBox] event in blackBox.noteContext(event) }
        contextEvents.start()

        // 로그인 항목은 상태만 읽는다. 앱이 스스로 등록하지 않는다(#84).
        loginItem.start()

        emergencyHotKey.start()
    }

    // MARK: - 종료 (Q12-2)

    /// `applicationShouldTerminate`에서 부른다. 되돌리기가 끝나야 하면 `.terminateLater`를 돌려주고, 끝나면 `reply`한다.
    /// 이미 종료를 시작했다면(신호가 또 왔다면) 같은 대기가 끝나기를 기다린다.
    public func applicationShouldTerminate(_ application: NSApplication) -> NSApplication.TerminateReply {
        if terminationRequested { return .terminateLater }
        terminationRequested = true

        // `reply`는 `.terminateLater`를 돌려준 뒤에 부른다. 대기 없이 바로 끝나면 `.terminateNow`를 돌려준다.
        let call = TerminationCall()
        systemEvents.stop()
        contextEvents.stop()
        controller.shutDown(cleanup: { [emergencyHotKey] in emergencyHotKey.shutDown() }) {
            if call.isInsideDelegateCall {
                call.finishedInline = true
            } else {
                application.reply(toApplicationShouldTerminate: true)
            }
        }
        call.isInsideDelegateCall = false
        return call.finishedInline ? .terminateNow : .terminateLater
    }

    private final class TerminationCall {
        var isInsideDelegateCall = true
        var finishedInline = false
    }

    // MARK: - 신호

    /// SIGTERM·SIGINT(`kill`, 터미널 Ctrl+C)를 `NSApp.terminate`로 보내 같은 종료 흐름을 탄다.
    /// 소스를 붙잡은 뒤에 신호의 기본 동작을 끈다. `kill -9`은 받을 수 없어 크래시 표식이 맡는다(Q13).
    private func installSignalHandlers() {
        let numbers = [SIGTERM, SIGINT]
        signalSources = numbers.map { number in
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated {
                    AppLog.shutdown.notice("신호 \(number, privacy: .public)를 받아 종료")
                    NSApplication.shared.terminate(nil)
                }
            }
            source.resume()
            return source
        }
        for number in numbers { signal(number, SIG_IGN) }
    }
}
