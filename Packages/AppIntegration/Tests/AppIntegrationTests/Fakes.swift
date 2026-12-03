import BoostEngines
import Foundation
import SystemBridge
@testable import AppIntegration

/// 호출 순서를 한 곳에 모은다. 슬라이더 쓰기와 엔진 reset의 앞뒤를 볼 때 쓴다 (Q5).
@MainActor
final class CallLog {
    private(set) var entries: [String] = []
    func add(_ entry: String) { entries.append(entry) }
    func index(of entry: String) -> Int? { entries.firstIndex(of: entry) }
}

/// 가짜 macOS 슬라이더. `set`은 기본으로 바로 값이 된다. `ignoresSet`이면 값이 그대로다(맨 위가 안 되는 경우).
@MainActor
final class FakeSlider: SliderAccess {
    var value: Float
    var getFails = false
    var setFails = false
    var ignoresSet = false
    /// `set`(바로 쓰기) 호출. 러너는 `setSmoothly`만 쓰므로 보통 비어 있어야 한다.
    private(set) var sets: [Float] = []
    /// `setSmoothly` 호출. 러너가 슬라이더를 쓰는 길이다. (#91)
    private(set) var smoothSets: [Float] = []
    /// `setSmoothly`가 돌려줄 값. `.instant`면 바로 쓰기로 물러난 것을 흉내 낸다.
    var smoothMode: SliderWriteMode = .smooth
    private let log: CallLog?

    init(_ value: Float, log: CallLog? = nil) {
        self.value = value
        self.log = log
    }

    func canChange() -> Bool { true }

    func get() throws(SliderError) -> Float {
        if getFails { throw .callFailed(symbol: "DisplayServicesGetBrightness", status: -1) }
        return value
    }

    func set(_ newValue: Float) throws(SliderError) {
        sets.append(newValue)
        log?.add("slider.set(\(newValue))")
        if setFails { throw .callFailed(symbol: "DisplayServicesSetBrightness", status: -1) }
        if !ignoresSet { value = newValue }
    }

    func setSmoothly(_ target: Float) throws(SliderError) -> SliderWriteMode {
        smoothSets.append(target)
        log?.add("slider.setSmoothly(\(target))")
        if setFails { throw .callFailed(symbol: "DisplayServicesSetBrightnessSmooth", status: -1) }
        if !ignoresSet { value = target }
        return smoothMode
    }
}

/// 가짜 엔진. 호출을 기록하고, 던질 오류와 `apply` 안에서 할 일을 지정한다.
@MainActor
final class FakeEngine: BoostEngineDriver {
    enum Call: Equatable {
        case probe
        case apply(Double)
        case reset
        /// 보통 끄기(#97)
        case release
        case restore
        /// 잠자기용 끄기(#104 G1). `reset`이 아니다.
        case suspend
        case setXDR(Bool)
    }

    private(set) var calls: [Call] = []
    var availability: EngineAvailability = .available
    /// 던질 오류. nil이면 성공
    var applyError: BoostEngineError?
    /// `apply` 안에서 부른다(엔진이 apply 안에서 동기로 `onEvent`를 부르는 경우)
    var onApply: (@MainActor (Double) -> Void)?
    var pendingWorkCount = 0
    var onEvent: (@MainActor (DirectEngineEvent) -> Void)?
    /// `presetKind()`가 돌려줄 값(#104). 기본은 모름(nil)이라 XDR 토글이 숨는다. 테스트가 정한다.
    var presetKindValue: DisplayPresetKind?
    /// `isSwitchingPreset`이 돌려줄 값. 테스트가 정한다.
    var isSwitchingPreset = false
    /// `modelSupport`·`modelIdentifier`가 돌려줄 값(PR 2). probe가 사용 가능이라고 할 때 `modelSupport`가 채워지는 것을 흉내 낸다.
    var modelSupportValue: ModelSupport?
    var modelIdentifierValue: String?
    var modelSupport: ModelSupport? { modelSupportValue }
    var modelIdentifier: String? { modelIdentifierValue }
    /// `setXDR`가 돌려줄 값(전환을 시작했는가)
    var setXDRResult = true
    /// `setXDR` 안에서 부른다(엔진이 전환을 시작한 것을 흉내 낼 때)
    var onSetXDR: (@MainActor (Bool) -> Void)?
    /// true면 `probe()`가 `releaseProbe()`가 불릴 때까지 기다린다.
    var holdsProbe = false
    private var heldProbe: CheckedContinuation<Void, Never>?
    private let log: CallLog?

    init(log: CallLog? = nil) {
        self.log = log
    }

    var applied: [Double] { calls.compactMap { if case .apply(let nits) = $0 { nits } else { nil } } }
    func count(_ call: Call) -> Int { calls.filter { $0 == call }.count }

    func probe() async -> EngineAvailability {
        calls.append(.probe)
        if holdsProbe {
            await withCheckedContinuation { heldProbe = $0 }
        }
        return availability
    }

    func releaseProbe() {
        heldProbe?.resume()
        heldProbe = nil
    }

    func apply(targetNits: Double) throws(BoostEngineError) {
        calls.append(.apply(targetNits))
        log?.add("engine.apply")
        onApply?(targetNits)
        if let applyError { throw applyError }
    }

    /// `reset()`·`release()` 안에서 부른다(엔진이 슬라이더를 흔드는 것을 흉내 낼 때)
    var onReset: (@MainActor () -> Void)?
    var onRelease: (@MainActor () -> Void)?

    func reset() {
        calls.append(.reset)
        log?.add("engine.reset")
        onReset?()
    }

    func release() {
        calls.append(.release)
        log?.add("engine.release")
        onRelease?()
    }

    func restoreSystemValues() {
        calls.append(.restore)
        log?.add("engine.restore")
    }

    func resetKeepingPreset() {
        calls.append(.suspend)
        log?.add("engine.suspend")
    }

    func presetKind() -> DisplayPresetKind? { presetKindValue }

    func setXDR(enabled: Bool) -> Bool {
        calls.append(.setXDR(enabled))
        log?.add("engine.setXDR(\(enabled))")
        onSetXDR?(enabled)
        return setXDRResult
    }
}

/// 만든 엔진을 모아 둔다. 설정을 바꾸면 새 엔진이 만들어지는지 본다 (Q14-4).
@MainActor
final class EngineBin {
    private(set) var engines: [FakeEngine] = []
    var availability: EngineAvailability = .available
    /// 새로 만드는 엔진의 `presetKind()` 값(#104)
    var presetKind: DisplayPresetKind?
    /// 새로 만드는 엔진의 기종 정보(PR 2)
    var modelSupport: ModelSupport?
    var modelIdentifier: String?
    /// 엔진을 만들 때 공장이 받은 N100(`N100Resolution`)을 차례로(PR 2). 엔진 설정 `nativeMaxNits`가 이 값에서 나온다.
    private(set) var factoryResolutions: [N100Resolution] = []
    let log: CallLog

    init(log: CallLog) {
        self.log = log
    }

    func make(resolution: N100Resolution? = nil) -> FakeEngine {
        if let resolution { factoryResolutions.append(resolution) }
        let engine = FakeEngine(log: log)
        engine.availability = availability
        engine.presetKindValue = presetKind
        engine.modelSupportValue = modelSupport
        engine.modelIdentifierValue = modelIdentifier
        engines.append(engine)
        return engine
    }
}

/// 가짜 키 탭. 테스트가 `press`로 처리 함수를 직접 부른다.
@MainActor
final class FakeKeyInput: KeyInputSource {
    var status: BrightnessKeyTapStatus = .stopped
    var onStatusChange: (@MainActor (BrightnessKeyTapStatus) -> Void)?
    /// `start`가 돌려줄 상태
    var startResult: BrightnessKeyTapStatus = .running
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private var handler: (@MainActor (BrightnessKeyEvent) -> KeyDisposition)?

    func start(handler: @escaping @MainActor (BrightnessKeyEvent) -> KeyDisposition) -> BrightnessKeyTapStatus {
        startCount += 1
        self.handler = startResult == .running ? handler : nil
        status = startResult
        return status
    }

    func stop() {
        stopCount += 1
        handler = nil
        status = .stopped
    }

    /// 상태가 스스로 바뀐 것을 흉내 낸다(탭이 내려감 등)
    func change(to newStatus: BrightnessKeyTapStatus) {
        status = newStatus
        onStatusChange?(newStatus)
    }

    var isListening: Bool { handler != nil }

    func press(
        _ direction: SystemBridge.BrightnessKeyDirection,
        modifiers: BrightnessKeyModifiers = [],
        isRepeat: Bool = false
    ) -> KeyDisposition {
        let event = BrightnessKeyEvent(direction: direction, isRepeat: isRepeat, modifiers: modifiers, timestamp: .now)
        return handler?(event) ?? .pass
    }
}

/// 손으로 움직이는 시계와 예약
@MainActor
final class FakeScheduler: AppScheduler {
    private(set) var clock = ContinuousClock.now
    private var queue: [Work] = []
    private var sequence = 0

    func now() -> ContinuousClock.Instant { clock }

    func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
        sequence += 1
        let item = Work(at: clock + delay, order: sequence, action: work)
        queue.append(item)
        return item
    }

    /// 시계를 앞으로 움직이며 때가 된 예약을 순서대로 부른다. `.zero`는 "다음 메인 루프 차례"를 흘려보낸다.
    func advance(_ duration: Duration) {
        let end = clock + duration
        while let next = queue.filter({ !$0.cancelled && $0.at <= end }).min(by: { ($0.at, $0.order) < ($1.at, $1.order) }) {
            queue.removeAll { $0 === next }
            clock = max(clock, next.at)
            next.action()
        }
        queue.removeAll { $0.cancelled }
        clock = end
    }

    var pendingCount: Int { queue.filter { !$0.cancelled }.count }

    final class Work: ScheduledWork {
        let at: ContinuousClock.Instant
        let order: Int
        let action: @MainActor () -> Void
        var cancelled = false
        init(at: ContinuousClock.Instant, order: Int, action: @escaping @MainActor () -> Void) {
            self.at = at
            self.order = order
            self.action = action
        }
        func cancel() { cancelled = true }
    }
}

@MainActor
final class FakeStatusReader: CoreBrightnessStatusReading {
    var result: Result<CoreBrightnessStatus, DisplayBrightnessCapError> = .success(
        CoreBrightnessStatus(displayBrightnessCap: 1600, headroom: 1.2, requestedHeadroom: 1.2, autoBrightnessEnabled: false)
    )
    private(set) var readCount = 0

    func read(completion: @escaping @MainActor (Result<CoreBrightnessStatus, DisplayBrightnessCapError>) -> Void) {
        readCount += 1
        completion(result)
    }

    func setAutoBrightness(_ isOn: Bool?) {
        result = .success(CoreBrightnessStatus(displayBrightnessCap: 1600, headroom: 1.2, requestedHeadroom: 1.2, autoBrightnessEnabled: isOn))
    }
}

@MainActor
final class FakeSettingsStore: SettingsStore {
    var stored: AppSettings?
    var loadError: (any Error)?
    var saveError: (any Error)?
    private(set) var saved: [AppSettings] = []

    func load() throws -> AppSettings? {
        if let loadError { throw loadError }
        return stored
    }

    func save(_ settings: AppSettings) throws {
        if let saveError { throw saveError }
        saved.append(settings)
        stored = settings
    }
}

@MainActor
final class FakeCrashMarker: CrashMarkerStore {
    private(set) var isSet: Bool
    /// 쓴 값을 차례로
    private(set) var writes: [Bool] = []

    init(isSet: Bool = false) {
        self.isSet = isSet
    }

    func set(_ isSet: Bool) {
        self.isSet = isSet
        writes.append(isSet)
    }
}

/// 가짜 메뉴 XDR 선택 저장소(#104). 저장한 값을 차례로 남긴다.
@MainActor
final class FakeXDRChoiceStore: XDRChoiceStore {
    private(set) var choice: Bool?
    private(set) var saves: [Bool?] = []

    init(choice: Bool? = nil) {
        self.choice = choice
    }

    func save(_ enabled: Bool?) {
        choice = enabled
        saves.append(enabled)
    }
}

@MainActor
final class Flag {
    var value: Bool
    init(_ value: Bool) { self.value = value }
}

/// 가짜 OSD. 받은 막대, `hide` 횟수, 받은 설정을 기록한다.
@MainActor
final class FakeOSD: OSDPresenting {
    private(set) var shown: [OSDBar] = []
    private(set) var hideCount = 0
    private(set) var applied: [OSDAppearance] = []

    func show(_ bar: OSDBar) { shown.append(bar) }
    func hide() { hideCount += 1 }
    func apply(_ appearance: OSDAppearance) { applied.append(appearance) }
}

// MARK: - 블랙박스 (#77)

/// 가짜 스냅숏 소스. 테스트가 `emit`으로 스냅숏을 직접 흘려 넣는다. 돌고 있지 않으면 흘려 넣어도 받는 곳이 없다.
@MainActor
final class FakeSnapshotSource: SnapshotSource {
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var modes: [SnapshotMode] = []
    private var handler: (@MainActor (DisplaySnapshot) -> Void)?

    var isRunning: Bool { handler != nil }

    func start(mode: SnapshotMode, onSnapshot: @escaping @MainActor (DisplaySnapshot) -> Void) {
        startCount += 1
        modes.append(mode)
        handler = onSnapshot
    }

    func stop() {
        stopCount += 1
        handler = nil
    }

    func emit(_ snapshot: DisplaySnapshot) { handler?(snapshot) }
}

/// 블랙박스 줄을 모으는 가짜. `os_log`를 읽지 않는다.
@MainActor
final class FakeBlackBoxSink: BlackBoxLogSink {
    private(set) var blackBoxLines: [String] = []
    private(set) var contextLines: [String] = []

    func blackBox(_ line: String) { blackBoxLines.append(line) }
    func context(_ line: String) { contextLines.append(line) }

    /// 스냅숏 줄(상대 시각 다음에 `level=`이 오는 줄)만
    var snapshotLines: [String] { blackBoxLines.filter { $0.contains(" level=") } }
}

/// 가짜 프레임버퍼. 읽기는 고정값이고, 쓰기 호출 수를 센다(블랙박스가 쓰지 않는지 본다).
@MainActor
final class FakeFramebuffer: FramebufferAccess {
    private(set) var reads: [FramebufferKey] = []
    private(set) var writes: [FramebufferKey] = []

    func read(_ key: FramebufferKey) throws(FramebufferError) -> Double {
        reads.append(key)
        return 1200
    }

    func write(_ key: FramebufferKey, nits: Double) throws(FramebufferError) {
        writes.append(key)
    }
}

@MainActor
final class FakeScreenHeadroom: ScreenHeadroomReading {
    func currentHeadroom() -> Double? { 1.2 }
}
