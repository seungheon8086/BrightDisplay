import BoostEngines
import CoreGraphics
import SystemBridge

/// 앱이 엔진에 바라는 것. `BoostEngine`에 없는 `onEvent`, `restoreSystemValues`, "예약 남음"까지 한 곳에 둔다. (R6 C1 Q1, Q12-2, Q13)
/// 실제는 `DirectEngineDriver`이고, 테스트는 호출을 기록하는 가짜로 바꾼다.
@MainActor
public protocol BoostEngineDriver: AnyObject {
    func probe() async -> EngineAvailability
    func apply(targetNits: Double) throws(BoostEngineError)
    func reset()
    /// 보통 끄기(`BoostEngine.release()`, #97). 사용자가 키·메뉴로 부스트에서 100% 이하로 갈 때만 부른다.
    func release()
    /// 비정상 종료 뒤 다음 실행에서 macOS 값을 되살린다(`DirectEngine.restoreSystemValues`).
    func restoreSystemValues()
    /// 잠자기용 끄기(`DirectEngine.resetKeepingPreset`, #104 G1). 레벨·cap만 되돌리고 프리셋과 저장소의 원래 프리셋 ID는 둔다.
    func resetKeepingPreset()
    /// 지금 프리셋의 종류. 모르면(probe 전, 전환 못 씀) nil
    func presetKind() -> DisplayPresetKind?
    /// 메뉴 XDR 토글(`DirectEngine.setXDR`). 전환을 시작했으면 true
    @discardableResult func setXDR(enabled: Bool) -> Bool
    /// 프리셋을 바꾸는 중이거나 바꾼 뒤 안정 대기 중인가
    var isSwitchingPreset: Bool { get }
    var onEvent: (@MainActor (DirectEngineEvent) -> Void)? { get set }
    /// 기종 지원 수준(`DirectEngine.modelSupport`). probe가 사용 가능이라고 하기 전에는 nil (PR 2)
    var modelSupport: ModelSupport? { get }
    /// 기종 식별자(예: `Mac17,6`). probe 전에도 읽을 수 있고, 못 읽으면 nil (PR 2)
    var modelIdentifier: String? { get }
    /// 엔진이 맡긴 예약(램프 단계, 되돌리기 흔들기 단계)이 몇 개 남았는가. 0이면 되돌리기가 끝났다.
    var pendingWorkCount: Int { get }
}

/// `DirectEngine`을 `BoostEngineDriver`로 잇는다. 엔진이 쓰는 시스템을 예약 수를 세는 것으로 감싼다.
@MainActor
public final class DirectEngineDriver: BoostEngineDriver {
    private let engine: DirectEngine
    private let system: WorkCountingDirectSystem

    public init(configuration: DirectEngineConfiguration, base: any DirectSystem = LiveDirectSystem()) {
        system = WorkCountingDirectSystem(base: base)
        engine = DirectEngine(configuration: configuration, system: system)
    }

    public var onEvent: (@MainActor (DirectEngineEvent) -> Void)? {
        get { engine.onEvent }
        set { engine.onEvent = newValue }
    }

    public var pendingWorkCount: Int { system.pendingWorkCount }
    public var modelSupport: ModelSupport? { engine.modelSupport }
    public var modelIdentifier: String? { system.modelIdentifier() }

    public func probe() async -> EngineAvailability { await engine.probe() }
    public func apply(targetNits: Double) throws(BoostEngineError) { try engine.apply(targetNits: targetNits) }
    public func reset() { engine.reset() }
    public func release() { engine.release() }
    public func restoreSystemValues() { engine.restoreSystemValues() }
    public func resetKeepingPreset() { engine.resetKeepingPreset() }
    public func presetKind() -> DisplayPresetKind? { engine.presetKind() }
    @discardableResult public func setXDR(enabled: Bool) -> Bool { engine.setXDR(enabled: enabled) }
    public var isSwitchingPreset: Bool { engine.isSwitchingPreset }
}

/// 엔진이 맡긴 예약을 세는 `DirectSystem`. 나머지는 감싼 시스템에 그대로 넘긴다.
///
/// direct-engine-lab의 `RecordingDirectSystem`과 같은 방법이다: 예약마다 `TrackedWork`를 만들어 강하게 붙잡는다.
/// 엔진이 예약을 놓아도(흔들기가 끝나 `wiggle = nil`) 불리거나 취소될 때까지 "끝남" 표시가 남는다.
/// 엔진이 새 예약을 한 뒤 옛 예약이 끝나므로(램프, 흔들기 단계), 이어지는 동안 수가 0이 되지 않는다.
@MainActor
final class WorkCountingDirectSystem: DirectSystem {
    private let base: any DirectSystem
    private var pending: Set<ObjectIdentifier> = []

    init(base: any DirectSystem) {
        self.base = base
    }

    var pendingWorkCount: Int { pending.count }

    // MARK: - DirectSystem

    var coreBrightness: any CoreBrightnessStatusReading { base.coreBrightness }
    func modelIdentifier() -> String? { base.modelIdentifier() }
    func builtInDisplay() -> CGDirectDisplayID? { base.builtInDisplay() }
    func now() -> ContinuousClock.Instant { base.now() }
    func makeFramebuffer() throws(FramebufferError) -> any FramebufferAccess { try base.makeFramebuffer() }
    func makeSlider(display: CGDirectDisplayID) throws(SliderError) -> any SliderAccess { try base.makeSlider(display: display) }

    func makeSnapshotSource(framebuffer: any FramebufferAccess, slider: any SliderAccess) -> any SnapshotSource {
        base.makeSnapshotSource(framebuffer: framebuffer, slider: slider)
    }

    func makePresetAccess(display: CGDirectDisplayID) throws(DisplayPresetError) -> any DisplayPresetAccess {
        try base.makePresetAccess(display: display)
    }

    func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
        let tracked = TrackedWork { [weak self] done in self?.pending.remove(ObjectIdentifier(done)) }
        pending.insert(ObjectIdentifier(tracked))
        // tracked를 클로저가 잡는다. 끝나면 inner를 놓아 고리를 끊는다.
        tracked.inner = base.schedule(after: delay) { [tracked] in
            work()
            tracked.finish()
        }
        return tracked
    }
}

/// 엔진이 맡긴 예약 하나. 불렸거나 취소되면 한 번만 끝났다고 알린다.
@MainActor
private final class TrackedWork: ScheduledWork {
    var inner: (any ScheduledWork)?
    private let onFinish: @MainActor (TrackedWork) -> Void
    private var finished = false

    init(onFinish: @escaping @MainActor (TrackedWork) -> Void) {
        self.onFinish = onFinish
    }

    func cancel() {
        inner?.cancel()
        finish()
    }

    func finish() {
        guard !finished else { return }
        finished = true
        inner = nil
        onFinish(self)
    }
}

extension DirectEngineConfiguration {
    /// 앱이 엔진에 넘기는 설정. N100은 설정 값이 아니라 실제로 쓰기로 정한 값(`N100Resolution.nits`: 덮어쓰기 → 프리셋 → 기본값)이다. (PR 2)
    @MainActor
    static func forApp(settings: AppSettings, n100: N100Resolution, presetRestoreStore: (any PresetRestoreStore)?) -> DirectEngineConfiguration {
        DirectEngineConfiguration(
            nativeMaxNits: n100.nits,
            followsSystemAutoBrightness: settings.followsSystemAutoBrightness,
            switchesPresetWhileBoosting: settings.switchesPresetWhileBoosting,
            presetRestoreStore: presetRestoreStore
        )
    }
}
