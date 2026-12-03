import BoostEngines
import CoreGraphics
import SystemBridge

/// 도구용 `DirectSystem`. 실제 시스템(`LiveDirectSystem`)을 감싸 엔진이 쓰는 것을 도구도 보게 한다. (#46)
///
/// - 스냅숏: 엔진이 만든 스냅숏 소스를 감싸 같은 스냅숏을 도구(`onSnapshot`)와 엔진에 차례로 넘긴다. 주기 읽기를 하나 더 돌리지 않는다.
/// - 소스가 돌기 시작하고 멈추는 것을 `onSourceRunningChanged`로 알린다(도구는 꺼진 동안만 직접 읽는다).
/// - 예약: 엔진이 맡긴 예약(램프 단계, 흔들기 단계)이 몇 개 남았는지 센다. 0이 되면 `onEngineWorkIdle`을 부른다.
///   reset 뒤 남은 예약은 흔들기뿐이라, 0이 되면 흔들기가 끝난 것이다. 엔진 API를 더하지 않고 종료 대기에 쓴다.
/// - 프레임버퍼·슬라이더: 엔진이 probe()에서 만든 것을 도구도 붙잡아 꺼진 동안 **읽기만** 한다.
///
/// 엔진 동작은 바꾸지 않는다. 모든 호출은 감싼 시스템에 그대로 넘긴다.
@MainActor
final class RecordingDirectSystem: DirectSystem {
    private let base: any DirectSystem
    /// 엔진이 읽는 기종 식별자를 이 값으로 덮어쓴다(`--pretend-model`). nil이면 진짜 값이다.
    let pretendModel: String?

    var onSnapshot: (@MainActor (DisplaySnapshot) -> Void)?
    var onSourceRunningChanged: (@MainActor (Bool) -> Void)?
    var onEngineWorkIdle: (@MainActor () -> Void)?

    /// probe()가 만든 마지막 프레임버퍼·슬라이더. 도구는 읽기만 한다.
    private(set) var framebuffer: (any FramebufferAccess)?
    private(set) var slider: (any SliderAccess)?
    private(set) var sourceIsRunning = false
    private var pendingWork: Set<ObjectIdentifier> = []

    init(base: any DirectSystem, pretendModel: String? = nil) {
        self.base = base
        self.pretendModel = pretendModel
    }

    /// 덮어쓰기 전의 진짜 기종 식별자(시작 출력용)
    func realModelIdentifier() -> String? { base.modelIdentifier() }

    /// 엔진이 맡긴 예약이 하나도 남지 않았는가
    var engineWorkIsIdle: Bool { pendingWork.isEmpty }

    // MARK: - DirectSystem

    var coreBrightness: any CoreBrightnessStatusReading { base.coreBrightness }
    func modelIdentifier() -> String? { pretendModel ?? base.modelIdentifier() }
    func builtInDisplay() -> CGDirectDisplayID? { base.builtInDisplay() }
    func now() -> ContinuousClock.Instant { base.now() }

    func makeFramebuffer() throws(FramebufferError) -> any FramebufferAccess {
        let made = try base.makeFramebuffer()
        framebuffer = made
        return made
    }

    func makeSlider(display: CGDirectDisplayID) throws(SliderError) -> any SliderAccess {
        let made = try base.makeSlider(display: display)
        slider = made
        return made
    }

    func makePresetAccess(display: CGDirectDisplayID) throws(DisplayPresetError) -> any DisplayPresetAccess {
        try base.makePresetAccess(display: display)
    }

    func makeSnapshotSource(framebuffer: any FramebufferAccess, slider: any SliderAccess) -> any SnapshotSource {
        TappedSnapshotSource(base: base.makeSnapshotSource(framebuffer: framebuffer, slider: slider), owner: self)
    }

    func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
        let tracked = TrackedWork { [weak self] done in self?.workFinished(done) }
        pendingWork.insert(ObjectIdentifier(tracked))
        // tracked를 강하게 잡는다. 엔진이 예약을 놓아도(흔들기 끝) 끝났다는 표시가 남아야 한다. 끝나면 inner를 놓아 고리를 끊는다.
        tracked.inner = base.schedule(after: delay) { [tracked] in
            work()
            tracked.finish()
        }
        return tracked
    }

    // MARK: - 내부

    fileprivate func sourceStarted() {
        guard !sourceIsRunning else { return }
        sourceIsRunning = true
        onSourceRunningChanged?(true)
    }

    fileprivate func sourceStopped() {
        guard sourceIsRunning else { return }
        sourceIsRunning = false
        onSourceRunningChanged?(false)
    }

    fileprivate func tap(_ snapshot: DisplaySnapshot) {
        onSnapshot?(snapshot)
    }

    private func workFinished(_ work: TrackedWork) {
        guard pendingWork.remove(ObjectIdentifier(work)) != nil, pendingWork.isEmpty else { return }
        onEngineWorkIdle?()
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

/// 엔진의 스냅숏 소스를 감싼다. 스냅숏은 도구에 먼저, 그다음 엔진에 넘긴다.
/// 도구가 먼저 받아야 엔진이 그 스냅숏을 처리하며 낸 사건 줄에 같은 값이 들어간다.
@MainActor
private final class TappedSnapshotSource: SnapshotSource {
    private let base: any SnapshotSource
    private weak var owner: RecordingDirectSystem?

    init(base: any SnapshotSource, owner: RecordingDirectSystem) {
        self.base = base
        self.owner = owner
    }

    func start(mode: SnapshotMode, onSnapshot: @escaping @MainActor (DisplaySnapshot) -> Void) {
        owner?.sourceStarted()
        base.start(mode: mode) { [weak owner] snapshot in
            owner?.tap(snapshot)
            onSnapshot(snapshot)
        }
    }

    func stop() {
        base.stop()
        owner?.sourceStopped()
    }
}
