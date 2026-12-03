import BoostEngines
import BrightnessCore
import Foundation
import Observation
import SystemBridge

/// 메뉴 화면에 보일 엔진 상태 한 줄. 문장은 화면(앱)이 만든다. (S2, FR-5)
public enum EngineStatus: Equatable, Sendable {
    /// 시작 직후 `probe()`를 기다리는 중
    case checking
    case ready
    case boosting
    /// 부스트 중 HDR 때문에 물러나 있다 (FR-6)
    case yieldedToHDR
    case unavailable(UnavailableReason)
}

/// 메뉴의 "최근 알림" 한 줄 (Q15)
public enum MenuNotice: Equatable, Sendable {
    case brightness(BrightnessNotice)
    /// 지난번 비정상 종료 뒤 밝기를 되돌렸다 (Q13). `presetRestored`는 저장소에 원래 프리셋 ID가 남아 있어 프리셋도 되돌렸는지(#104 F2)
    case crashRecovered(presetRestored: Bool)
    /// 한 번 더 해도 프리셋 바꾸기가 확인되지 않았다(#104 결정 6). `target`은 바꾸려던 프리셋이다.
    case presetSwitchUnconfirmed(target: DisplayPresetKind)
}

/// 메뉴 "XDR" 토글의 모양 (#104 D). 문장은 화면(앱)이 만든다.
public enum XDRToggleState: Equatable, Sendable {
    /// 프리셋을 모르거나(probe 전, 전환 불가) 그 밖의 프리셋이다. 토글 줄을 보이지 않는다.
    case hidden
    /// XDR(Apple XDR Display, P3-1600)
    case on
    /// 꺼짐(Apple Display, P3-500)
    case off
    /// 전환 확인과 안정 대기 중. 토글을 잠그고 목표 쪽 값(`to`: true면 XDR)으로 보인다.
    case switching(to: Bool)
}

/// 앱의 중심. 사건을 받아 상태 머신에 넣고, 낸 할 일을 실행기에 넘기고, 메뉴에 보일 값을 든다. (R6 C1 Q1)
///
/// ## 모양
/// - `send(_:)`로 들어온 사건은 줄에 넣고 한 번에 하나씩 상태 머신에 넣는다. 처리 중(할 일을 실행하는 동안)에 생긴 사건은
///   줄에만 들어가고, 지금 배열이 끝난 뒤 차례로 처리된다 (Q7-1).
/// - 밝기 키 처리 함수는 계산만 한다. 엔진·슬라이더 쓰기는 하지 않고, 삼킨 키는 다음 메인 루프 차례에 사건으로 넣는다 (Q3).
/// - 시스템(엔진, 키 탭, 슬라이더, 시계, 저장소)은 모두 프로토콜로 받는다. 테스트는 가짜를 넣는다.
///
/// 배터리·전원·발열을 이유로 밝기를 낮추지 않는다(P1). 1000nit 상한은 여기서 계산하지 않는다. nit는 상태 머신 값 그대로 엔진에 간다(P6).
@MainActor
@Observable
public final class BrightnessController {
    // MARK: - 메뉴가 보는 값

    public internal(set) var state: BrightnessState
    public internal(set) var engineAvailable = false
    public internal(set) var autoBrightnessOn = false
    /// 마지막 `probe()`가 사용 불가라고 한 이유. 사용할 수 있으면 nil
    public internal(set) var engineUnavailableReason: UnavailableReason?
    /// 첫 `probe()` 결과를 기다리는 중
    public internal(set) var isCheckingEngine = true
    public internal(set) var latestNotice: MenuNotice?
    /// 알림이 온 뒤 3초 동안 true. 메뉴바 아이콘이 바뀐다 (Q15)
    public internal(set) var isNoticeFlashing = false
    /// 부스트 밖에서 HDR 화면이 보인다(설정 "HDR 표시: 항상"일 때만 읽는다). 부스트 중의 HDR은 `engineStatus == .yieldedToHDR`가 말한다. (FR-6, #84)
    public internal(set) var hdrVisibleOutsideBoost = false
    /// 부스트 중 HDR이 보인다(엔진 사건 `hdrVisibilityChanged`, #104 H4). 모든 프리셋에서 나오고 부스트가 끝나면 false다.
    /// 메뉴는 `engineStatus == .boosting`이고 이 값이 true일 때 "HDR 표시 중 (부스트 유지)" 줄을 보인다.
    public internal(set) var hdrVisibleDuringBoost = false
    /// 메뉴 XDR 토글의 모양. `refreshXDRToggle()` 한 곳에서만 바꾼다.
    public internal(set) var xdrToggle: XDRToggleState = .hidden
    /// 지금 프리셋이 XDR·P3-500이 아니라 그 밖의 프리셋(Adobe RGB 등)이다. 메뉴가 경고 줄을 보인다(#104 F6).
    public internal(set) var isOnUnsupportedPreset = false
    public internal(set) var keyStatus: BrightnessKeyTapStatus = .stopped
    public internal(set) var settings: AppSettings
    /// 지금 쓰는 N100과 그 출처(덮어쓰기 / 프리셋 / 기본값 / 넓힐 구간 없음). 설정 창 N100 칸과 진단이 읽는다. (PR 2)
    public internal(set) var n100: N100Resolution
    /// 기종 지원 수준. 엔진의 첫 probe가 사용 가능이라고 한 뒤에 채워지고, 엔진을 새로 만들면 다시 nil이다. 메뉴의 "실험적 지원 기종" 줄이 읽는다. (PR 2)
    public internal(set) var modelSupport: ModelSupport?
    /// 기종 식별자(예: `Mac17,6`). probe 전에도 읽고, 못 읽으면 nil이다. 메뉴의 실험적 줄, "문제 알리기…", 진단이 쓴다. (PR 2)
    public var modelIdentifier: String? { engine.modelIdentifier }
    /// N100 칸 옆에 보일 이유. 마지막 입력이 받아들여지면 nil
    public internal(set) var nativeMaxNitsError: NativeMaxNitsError?

    /// 메뉴 슬라이더 위치(0.0–2.0). 화면에 숫자로 보이지 않는다 (FR-1).
    public var position: Double { state.position }

    public var engineStatus: EngineStatus {
        if case .boosting(_, let yielding) = state { return yielding ? .yieldedToHDR : .boosting }
        if engineAvailable { return .ready }
        if isCheckingEngine { return .checking }
        return .unavailable(engineUnavailableReason ?? .notProbed)
    }

    // MARK: - 내부 상태 (화면이 읽지 않는다)

    @ObservationIgnored var machine: BrightnessStateMachine
    @ObservationIgnored var runner: BrightnessActionRunner!
    @ObservationIgnored var engine: any BoostEngineDriver
    /// 설정을 바꿔 새 엔진으로 갈아탄 옛 엔진. 되돌리기 흔들기가 끝날 때까지 붙잡아 둔다.
    /// 엔진은 예약 클로저에 `weak self`로 들어 있어, 놓아 버리면 슬라이더를 되돌리는 단계가 사라진다.
    @ObservationIgnored var retiredEngines: [any BoostEngineDriver] = []

    let keyInput: any KeyInputSource
    let statusReader: any CoreBrightnessStatusReading
    let scheduler: any AppScheduler
    let osd: any OSDPresenting
    let settingsStore: any SettingsStore
    let crashMarker: any CrashMarkerStore
    /// 직전 밝기 위치 저장소(#84). nil이면 저장하지도 읽지도 않는다.
    let lastPosition: (any LastPositionStore)?
    /// 부스트 밖 HDR 읽기(#84). nil이면(읽을 부품을 안 넘김) 읽지 않는다.
    let hdrWatcher: HDRWatcher?
    let isAccessibilityTrusted: @MainActor () -> Bool
    /// 엔진을 만든다. 둘째 값은 실제로 쓰는 N100(`N100Resolution.nits`)이다. 엔진 설정 `nativeMaxNits`에 그대로 넘긴다.
    let engineFactory: @MainActor (AppSettings, N100Resolution) -> any BoostEngineDriver
    /// 시작 때 한 번 읽은 프리셋의 N100 판정. 다시 읽지 않는다(NFR-6). 설정을 바꿔 엔진을 새로 만들 때도 이 값을 다시 쓴다. (PR 2)
    let presetBasis: N100PresetBasis
    /// 엔진이 원래 프리셋 ID를 적어 두는 곳(#104). 엔진 설정(`engineFactory`)과 같은 것이다. 시작 때 남은 ID가 있으면 되돌린다(F2).
    /// nil이면 이 기능을 쓰지 않는다(테스트).
    let presetRestoreStore: (any PresetRestoreStore)?
    /// 메뉴 XDR 선택 저장소(#104 F1). nil이면 저장하지도 읽지도 않는다.
    let xdrChoice: (any XDRChoiceStore)?
    /// 엔진 문제 사건 앞뒤 값을 남기는 블랙박스(#77). 기록만 하고 컨트롤러 동작을 바꾸지 않는다. nil이면 쓰지 않는다.
    let blackBox: BlackBoxRecorder?
    /// 슬라이더를 읽고 쓸 수 있는가. 없으면 엔진을 쓰지 않는다.
    let sliderIsUsable: Bool

    @ObservationIgnored var eventQueue: [BrightnessEvent] = []
    @ObservationIgnored var isProcessing = false
    @ObservationIgnored var hasStarted = false
    @ObservationIgnored var isShuttingDown = false
    @ObservationIgnored var shutdownCompletions: [@MainActor () -> Void] = []
    @ObservationIgnored var shutdownWork: (any ScheduledWork)?

    @ObservationIgnored var deferredWork: [@MainActor () -> Void] = []
    @ObservationIgnored var deferredHandle: (any ScheduledWork)?

    @ObservationIgnored var probeTask: Task<Void, Never>?
    @ObservationIgnored var wakeTask: Task<Void, Never>?
    @ObservationIgnored var lastWarmUpAt: ContinuousClock.Instant?
    @ObservationIgnored var sleepReasons = SleepReasons()

    @ObservationIgnored var noticeWork: (any ScheduledWork)?
    /// 미뤄 둔 OSD 설정 저장. nil이면 저장할 것이 밀려 있지 않다.
    @ObservationIgnored var osdSaveWork: (any ScheduledWork)?
    @ObservationIgnored var lastBlockerNoticeAt: ContinuousClock.Instant?

    /// 시작 때 크래시 표식이 있었거나 저장소에 원래 프리셋 ID가 남아 있었고, 아직 되돌리지 못했다 (Q13, F2)
    @ObservationIgnored var crashRecoveryPending: Bool
    /// 시작 때 크래시 표식이 있었는가. 표식 없이 프리셋 ID만 남은 경우(종료 대기가 모자란 때)는 알리지 않는다(H2).
    @ObservationIgnored let launchCrashMarkerWasSet: Bool
    /// 이 실행에서 표식을 써 둔 상태인가
    @ObservationIgnored var markerWritten = false

    // 메뉴 XDR 토글 (#104)
    /// 메뉴로 부탁한 목표(true면 XDR). 전환이 끝나면 지운다. `.switching(to:)`의 목표를 정하는 데 쓴다.
    @ObservationIgnored var requestedXDR: Bool?
    /// 전환 중 250ms마다 토글을 다시 읽는 예약. 전환 중이 아니면 없다(대기 중 주기 타이머 없음, NFR-6).
    @ObservationIgnored var xdrPollWork: (any ScheduledWork)?
    /// 마지막으로 토글을 읽었을 때 부스트 중이었는가. 부스트에 들어가고 나올 때 다시 읽으려고 든다.
    @ObservationIgnored var toggleSawBoosting = false
    /// 시작 때 저장된 메뉴 선택(false)을 다시 적용했다. 이 실행에서 한 번만 한다(결정 A).
    @ObservationIgnored var xdrChoiceApplied = false

    // 설정을 바꿔 엔진을 새로 만든 뒤, 옛 엔진의 프리셋 되돌리기가 끝나기를 기다린다 (F8, H3)
    /// 새 엔진의 첫 probe 전에 옛 엔진들의 예약이 0이 되기를 기다려야 한다
    @ObservationIgnored var mustWaitForRetired = false
    @ObservationIgnored var retiredWait: RetiredEngineWait?

    // 시작할 때 밝기 "직전 밝기로"의 복원 대기 (#84, Q2-3). 1.0 초과 위치만 여기서 기다린다.
    /// 복원할 위치. nil이면 기다리는 것이 없다(처음부터 없었거나, 복원했거나, 취소됐다)
    @ObservationIgnored var pendingRestorePosition: Double?
    /// 첫 probe가 "사용 가능"이라고 했다
    @ObservationIgnored var restoreProbeAvailable = false
    /// 시작 때 자동 밝기 읽기가 끝났다(성공·실패·값 없음 모두)
    @ObservationIgnored var autoBrightnessReadFinished = false

    // MARK: Claude가 정한 내부 값

    /// 같은 이유의 알림을 키 반복으로 이 시간 안에 또 띄우지 않는다. 막는 이유가 있는 채 위 키를 누르고 있어도 아이콘이 깜빡이지 않게 한다.
    static let blockerNoticeInterval: Duration = .seconds(2)
    /// 알림 때문에 메뉴바 아이콘이 바뀌는 시간 (Q15)
    static let noticeFlashDuration: Duration = .seconds(3)
    /// OSD 설정은 슬라이더를 끄는 동안 초당 수십 번 바뀐다. 마지막 변경 뒤 이 시간이 지나면 한 번만 저장한다. 종료 때는 바로 저장한다.
    static let osdSaveDelay: Duration = .milliseconds(300)
    /// `probe()`를 이 간격 안에 또 부르지 않는다. 엔진이 읽은 `DisplayBrightnessCap`은 3초 동안 쓰이므로 그 안쪽의 짧은 값이다.
    static let warmUpMinInterval: Duration = .seconds(1)
    /// 종료 때 엔진 예약이 끝나기를 기다리는 최대 시간과 확인 간격 (Q12-2)
    static let shutdownWaitLimit: Duration = .seconds(3)
    /// 프리셋 되돌리기가 있는 종료의 대기 상한(R2). 보통 약 3.7초(확인 + 안정 대기 2.5초 + 흔들기 약 1초)에 끝난다.
    static let shutdownPresetWaitLimit: Duration = .seconds(10)
    static let shutdownPollInterval: Duration = .milliseconds(50)
    /// 전환 중 XDR 토글을 다시 읽는 간격 (Claude가 정함)
    static let xdrPollInterval: Duration = .milliseconds(250)
    /// 새 엔진의 첫 probe 전에 옛 엔진의 예약이 0이 되기를 기다리는 최대 시간(H3). 옛 엔진의 되돌리기는 최대 약 9.5초다.
    static let retiredWaitLimit: Duration = .seconds(12)

    private static let defaultN100: NativeMaxNits = {
        do {
            return try NativeMaxNits(AppSettings.defaultNativeMaxNits)
        } catch {
            fatalError("기본 N100은 항상 유효하다")
        }
    }()

    /// 프리셋 판정과 덮어쓰기로 N100을 정하고, 상태 머신이 받는 형(`NativeMaxNits`)으로도 돌려준다.
    /// 정한 값이 `NativeMaxNits`가 받지 않는 범위면(프리셋 판정이 1000 이상인 값을 `.preset`으로 넘긴 경우 등, 정상 경로에서는 없다)
    /// 기본값으로 물러난다. 이때도 값과 출처가 서로 맞게 `.fallback(.keyMissing)`으로 바꿔 돌려준다.
    static func resolveN100(basis: N100PresetBasis, overrideNits: Double?) -> (resolution: N100Resolution, nits: NativeMaxNits) {
        let resolution = N100Resolution(basis: basis, overrideNits: overrideNits)
        if let nits = try? NativeMaxNits(resolution.nits) { return (resolution, nits) }
        AppLog.settings.error("N100 \(resolution.nits, privacy: .public)이 범위 밖이라 기본값을 씀")
        return (N100Resolution(basis: .fallback(.keyMissing), overrideNits: nil), defaultN100)
    }

    // MARK: - 만들기

    /// 시작 순서의 앞부분(지시 10번): 슬라이더 동기 읽기 → 설정 읽기 → 상태 머신 생성(엔진 사용 가능 false).
    /// 상태 머신이 N100을 필요로 해서 설정 읽기가 상태 머신 생성보다 먼저다.
    /// 나머지(자동 밝기·probe, 크래시 표식, 키 탭)는 `start()`에서 한다.
    ///
    /// - Parameters:
    ///   - slider: 내장 디스플레이 슬라이더. 못 만들었으면 nil이고, 위치 1.0으로 시작하며 엔진 사용 불가로 둔다.
    ///   - sliderUnavailableReason: `slider`가 nil인 이유. 메뉴에 보인다.
    ///   - blackBox: 엔진 사건 앞뒤 값을 남기는 블랙박스. 컨트롤러는 부스트 여부·엔진 사건·종료만 알려 준다.
    ///   - screenHeadroom: 화면 밝기 여유값 읽기(FR-6, #84). 설정 "HDR 표시: 항상"일 때 부스트 밖에서 0.5초마다 읽는다. nil이면 읽지 않는다.
    ///   - lastPosition: 직전 밝기 위치 저장소(FR-8, #84). 정상 종료 때 쓰고, 설정이 "직전 밝기로"이면 시작 때 읽는다.
    ///   - presetRestoreStore: 엔진이 원래 프리셋 ID를 적어 두는 저장소(#104). `engineFactory`가 엔진에 넘기는 것과 같은 것을 준다.
    ///     시작 때 ID가 남아 있으면 되돌린다(F2). nil이면 쓰지 않는다.
    ///   - xdrChoice: 메뉴 XDR 선택 저장소(#104 F1). nil이면 저장하지도 읽지도 않는다.
    ///   - presetBasis: 시작 때 한 번 읽은 프리셋의 N100 판정(PR 2). 설정의 덮어쓰기가 없으면 이 값으로 N100을 정한다. 기본은 "읽지 않음"(기본값 500).
    public init(
        slider: (any SliderAccess)?,
        sliderUnavailableReason: UnavailableReason? = nil,
        engineFactory: @escaping @MainActor (AppSettings, N100Resolution) -> any BoostEngineDriver,
        keyInput: any KeyInputSource,
        statusReader: any CoreBrightnessStatusReading,
        scheduler: any AppScheduler,
        settingsStore: any SettingsStore,
        crashMarker: any CrashMarkerStore,
        osd: any OSDPresenting,
        isAccessibilityTrusted: @escaping @MainActor () -> Bool,
        blackBox: BlackBoxRecorder? = nil,
        lastPosition: (any LastPositionStore)? = nil,
        screenHeadroom: (any ScreenHeadroomReading)? = nil,
        presetRestoreStore: (any PresetRestoreStore)? = nil,
        xdrChoice: (any XDRChoiceStore)? = nil,
        presetBasis: N100PresetBasis = .notRead
    ) {
        // 1. 슬라이더
        var startPosition = 1.0
        var usableSlider = slider
        var sliderReason = sliderUnavailableReason
        if let slider {
            do {
                startPosition = Double(try slider.get())
            } catch {
                AppLog.controller.error("시작 때 슬라이더를 읽지 못함: \(String(describing: error), privacy: .public)")
                usableSlider = nil
                sliderReason = .missingSymbol(DisplayServicesSlider.getSymbol)
            }
        } else if sliderReason == nil {
            sliderReason = .noBuiltInDisplay
        }

        // 2. 설정
        var loaded = AppSettings()
        do {
            if let stored = try settingsStore.load() { loaded = stored }
        } catch {
            AppLog.settings.error("설정을 읽지 못해 기본값을 씀: \(String(describing: error), privacy: .public)")
        }
        // 덮어쓰기는 파일에서 읽을 때(`AppSettings`) 범위를 이미 검사했다. 다른 저장소가 범위 밖 값을 주면 여기서 지운다(자동으로 둠).
        // 프리셋 판정(`presetBasis`)은 시작 때 한 번만 읽은 값이다.
        if let value = loaded.nativeMaxNitsOverride, (try? NativeMaxNits(value)) == nil {
            AppLog.settings.error("설정의 N100 덮어쓰기가 범위 밖이라 자동으로 둠: \(value, privacy: .public)")
            loaded.nativeMaxNitsOverride = nil
        }
        let (resolution, n100) = Self.resolveN100(basis: presetBasis, overrideNits: loaded.nativeMaxNitsOverride)

        // 3. 상태 머신 (엔진 사용 가능 false)
        let machine = BrightnessStateMachine(
            n100: n100,
            followsSystemAutoBrightness: loaded.followsSystemAutoBrightness,
            systemBrightness: startPosition,
            autoBrightnessOn: false,
            engineAvailable: false
        )
        self.machine = machine
        state = machine.state
        settings = loaded
        self.presetBasis = presetBasis
        self.n100 = resolution
        sliderIsUsable = usableSlider != nil
        if usableSlider == nil {
            isCheckingEngine = false
            engineUnavailableReason = sliderReason
        }
        self.engineFactory = engineFactory
        self.blackBox = blackBox
        engine = engineFactory(loaded, resolution)
        self.keyInput = keyInput
        self.statusReader = statusReader
        self.scheduler = scheduler
        self.osd = osd
        // 저장된 OSD 설정을 OSD에 한 번 넘긴다.
        osd.apply(loaded.osd)
        self.settingsStore = settingsStore
        self.crashMarker = crashMarker
        self.lastPosition = lastPosition
        self.presetRestoreStore = presetRestoreStore
        self.xdrChoice = xdrChoice
        hdrWatcher = screenHeadroom.map { HDRWatcher(reader: $0, scheduler: scheduler) }
        self.isAccessibilityTrusted = isAccessibilityTrusted
        launchCrashMarkerWasSet = crashMarker.isSet
        crashRecoveryPending = crashMarker.isSet || presetRestoreStore?.savedPresetID != nil

        runner = makeRunner(slider: usableSlider)
        attach(engine)
        AppLog.controller.notice("시작 위치 \(startPosition, privacy: .public), N100 \(resolution.reportText, privacy: .public), 따름 \(loaded.followsSystemAutoBrightness, privacy: .public), 슬라이더 \(self.sliderIsUsable, privacy: .public), 크래시 복구 대기 \(self.crashRecoveryPending, privacy: .public)(표식 \(self.launchCrashMarkerWasSet, privacy: .public))")
    }

    private func makeRunner(slider: (any SliderAccess)?) -> BrightnessActionRunner {
        BrightnessActionRunner(
            engine: engine,
            slider: slider,
            scheduler: scheduler,
            osd: osd,
            hooks: BrightnessActionRunner.Hooks(
                emit: { [weak self] in self?.send($0) },
                notice: { [weak self] in self?.noticeFromMachine($0) },
                engineUnavailable: { [weak self] in self?.engineUnavailableReason = $0 },
                execute: { [weak self] body in
                    if let self { executing(body) } else { body() }
                }
            )
        )
    }

    /// 시작의 나머지: 자동 밝기 읽기·probe(비동기) → 크래시 표식 확인 → 키 탭 시작. 긴급 키 등록은 `AppModel`이 한다.
    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        AppLog.controller.notice("start")
        // 시작 밝기는 첫 probe보다 먼저 정한다. 100% 이하는 엔진이 필요 없어 곧바로 쓰고, 1.0 초과는 probe 뒤로 미룬다(#84).
        applyStartBrightness()
        warmUp(.start, force: true)
        startKeyInput()
        updateHDRWatch()
    }

    // MARK: - 사건 줄 (Q7-1)

    /// 사건 하나를 넣는다. 처리 중이면 줄에만 들어가고 지금 배열이 끝난 뒤 처리된다.
    public func send(_ event: BrightnessEvent) {
        if isShuttingDown, event != .willTerminate {
            AppLog.controller.info("종료 중이라 사건을 버림: \(String(describing: event), privacy: .public)")
            return
        }
        eventQueue.append(event)
        guard !isProcessing else { return }
        drain()
    }

    private func drain() {
        isProcessing = true
        defer { isProcessing = false }
        while !eventQueue.isEmpty {
            process(eventQueue.removeFirst())
        }
    }

    /// 배열 밖에서 엔진을 부르는 동안 생기는 사건을 줄에 넣게 한 뒤, 끝나면 줄을 처리한다.
    func executing(_ body: @MainActor () -> Void) {
        if isProcessing {
            body()
            return
        }
        isProcessing = true
        body()
        isProcessing = false
        if !eventQueue.isEmpty { drain() }
        // 미뤄 둔 apply가 엔진에서 프리셋 전환을 시작했을 수 있다(#104).
        refreshXDRToggleIfSwitchingChanged()
    }

    private func process(_ event: BrightnessEvent) {
        let actions = machine.handle(event)
        AppLog.controller.notice("사건 \(String(describing: event), privacy: .public) → 상태 \(String(describing: self.machine.state), privacy: .public), 할 일 \(actions.count, privacy: .public)개")
        syncFromMachine()
        runner.run(actions)
        // `apply`가 프리셋 전환을 시작했거나 `reset`이 되돌리기를 시작했을 수 있다(#104). 바뀐 것이 있을 때만 읽는다.
        refreshXDRToggleIfSwitchingChanged()
    }

    /// 상태 머신의 값을 화면용 값으로 옮기고, 크래시 표식을 맞춘다. 같은 값이면 쓰지 않는다(화면이 다시 그려지지 않게).
    func syncFromMachine() {
        if state != machine.state { state = machine.state }
        if engineAvailable != machine.engineAvailable { engineAvailable = machine.engineAvailable }
        if autoBrightnessOn != machine.autoBrightnessOn { autoBrightnessOn = machine.autoBrightnessOn }
        updateCrashMarker()
        // 블랙박스는 부스트 상태가 바뀔 때 읽기를 시작하고 멈춘다. 같은 값이면 아무것도 하지 않는다.
        blackBox?.setBoosting(Self.isBoosting(machine.state))
        // 부스트에 들어가면 읽기를 멈추고, 나오면 다시 읽는다(#84).
        updateHDRWatch()
        // 부스트가 끝나면 부스트 중 HDR 표시도 끝난다(H4). 부스트에 들어가고 나올 때 XDR 토글을 다시 읽는다.
        let boosting = Self.isBoosting(machine.state)
        if !boosting, hdrVisibleDuringBoost { hdrVisibleDuringBoost = false }
        if boosting != toggleSawBoosting {
            toggleSawBoosting = boosting
            refreshXDRToggle()
        }
    }

    private static func isBoosting(_ state: BrightnessState) -> Bool {
        if case .boosting = state { true } else { false }
    }

    /// 부스트가 되면 쓰고 부스트가 아니게 되면 지운다. 바뀔 때만 쓴다. (Q13)
    private func updateCrashMarker() {
        let boosting: Bool = if case .boosting = machine.state { true } else { false }
        guard boosting != markerWritten else { return }
        markerWritten = boosting
        crashMarker.set(boosting)
        AppLog.controller.notice("크래시 표식 \(boosting ? "씀" : "지움", privacy: .public)")
    }

    // MARK: - 엔진 사건

    func attach(_ driver: any BoostEngineDriver) {
        driver.onEvent = { [weak self, weak driver] event in
            guard let self, let driver, driver === engine else { return }
            engineEventReceived(event)
        }
    }

    private func engineEventReceived(_ engineEvent: DirectEngineEvent) {
        let translated = EventTranslation.event(for: engineEvent, sliderValue: { runner.currentSliderValue() })
        AppLog.engineEvents.notice("엔진 사건 \(String(describing: engineEvent), privacy: .public) → \(translated.map { String(describing: $0) } ?? "기록만", privacy: .public)")
        // 블랙박스에 먼저 알린다. `send`가 상태를 바꿔 부스트가 끝나기 전에 덩어리를 열어야, 끝난 뒤 뒤 구간을 마저 읽는다(Q1-3).
        blackBox?.engineEvent(engineEvent)
        // 상태 머신 사건이 없는 사건: 메뉴 표시로만 간다(#104).
        switch engineEvent {
        case .presetSwitched:
            refreshXDRToggle()
        case .presetSwitchUnconfirmed(let target):
            showNotice(.presetSwitchUnconfirmed(target: target))
            refreshXDRToggle()
        case .hdrVisibilityChanged(let visible):
            // 부스트 밖에서 온 사건(부스트가 막 끝난 뒤 등)은 무시한다. 부스트가 끝나면 `syncFromMachine`이 false로 둔다.
            if Self.isBoosting(machine.state), hdrVisibleDuringBoost != visible { hdrVisibleDuringBoost = visible }
        default:
            break
        }
        if let translated { send(translated) }
    }

    // MARK: - 알림 (Q15)

    /// 상태 머신이 낸 `notify`를 처리하는 길. 막는 이유 알림(자동 밝기 켬, 엔진 사용 불가, 지원하지 않는 프리셋)은 같은 이유를
    /// `blockerNoticeInterval` 안에 다시 띄우지 않는다. 막는 이유가 있는 채 위 키를 누르고 있어도 아이콘이 깜빡이지 않게 한다 (C2 Q5-5).
    /// 엔진 오류와 긴급 해제는 늘 띄운다.
    func noticeFromMachine(_ notice: BrightnessNotice) {
        switch notice {
        case .autoBrightnessOn, .engineUnavailable, .unsupportedPreset:
            let now = scheduler.now()
            if latestNotice == .brightness(notice), let last = lastBlockerNoticeAt, now - last < Self.blockerNoticeInterval { return }
            lastBlockerNoticeAt = now
        case .engineFailed, .emergencyReleased, .presetSwitchFailed, .presetChangedOutside:
            break
        }
        showNotice(.brightness(notice))
    }

    func showNotice(_ notice: MenuNotice) {
        AppLog.controller.notice("알림: \(String(describing: notice), privacy: .public)")
        latestNotice = notice
        isNoticeFlashing = true
        noticeWork?.cancel()
        noticeWork = scheduler.schedule(after: Self.noticeFlashDuration) { [weak self] in
            self?.isNoticeFlashing = false
            self?.noticeWork = nil
        }
    }

    // MARK: - 미룸

    /// 다음 메인 루프 차례에 한다. 키 처리 함수가 계산만 하게 하려고 쓴다. (Q3)
    func deferToNextTurn(_ work: @escaping @MainActor () -> Void) {
        deferredWork.append(work)
        guard deferredHandle == nil else { return }
        deferredHandle = scheduler.schedule(after: .zero) { [weak self] in self?.flushDeferred() }
    }

    private func flushDeferred() {
        deferredHandle = nil
        let items = deferredWork
        deferredWork = []
        for item in items { item() }
    }
}
