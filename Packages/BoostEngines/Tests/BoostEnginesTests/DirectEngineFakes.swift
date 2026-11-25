import CoreGraphics
import SystemBridge
@testable import BoostEngines

/// 가짜 D 시스템. 시계와 예약을 손으로 움직이고, 스냅숏은 테스트가 넣는다. (R5)
@MainActor
final class FakeDirectSystem: DirectSystem {
    var model: String? = "MacBookPro18,1"
    var display: CGDirectDisplayID? = 1
    let framebuffer = FakeFramebuffer(level: 600, cap: 600)
    let slider = FakeSlider(1)
    var framebufferError: FramebufferError?
    var sliderError: SliderError?
    let cbd = FakeStatusReader()
    var coreBrightness: any CoreBrightnessStatusReading { cbd }
    let source = FakeSnapshotSource()

    private(set) var clock = ContinuousClock.now
    private var queue: [Work] = []
    private var sequence = 0

    func modelIdentifier() -> String? { model }
    func builtInDisplay() -> CGDirectDisplayID? { display }
    func makeFramebuffer() throws(FramebufferError) -> any FramebufferAccess {
        if let framebufferError { throw framebufferError }
        return framebuffer
    }
    func makeSlider(display: CGDirectDisplayID) throws(SliderError) -> any SliderAccess {
        if let sliderError { throw sliderError }
        return slider
    }
    func makeSnapshotSource(framebuffer: any FramebufferAccess, slider: any SliderAccess) -> any SnapshotSource { source }
    func now() -> ContinuousClock.Instant { clock }

    func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
        sequence += 1
        let item = Work(at: clock + delay, order: sequence, action: work)
        queue.append(item)
        return item
    }

    /// 시계를 앞으로 움직이며 때가 된 예약을 순서대로 부른다.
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

    var pendingWork: Int { queue.filter { !$0.cancelled }.count }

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
    func read(completion: @escaping @MainActor (Result<CoreBrightnessStatus, DisplayBrightnessCapError>) -> Void) {
        completion(result)
    }
}

@MainActor
final class FakeSnapshotSource: SnapshotSource {
    private(set) var handler: (@MainActor (DisplaySnapshot) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0
    var isRunning: Bool { handler != nil }
    /// `start` 안에서 부른다. 실제 `PeriodicSnapshotSource`처럼 첫 틱을 바로 넘기는 경우를 흉내 낸다.
    var onStart: (@MainActor () -> Void)?

    func start(mode: SnapshotMode, onSnapshot: @escaping @MainActor (DisplaySnapshot) -> Void) {
        startCount += 1
        handler = onSnapshot
        onStart?()
    }
    func stop() {
        stopCount += 1
        handler = nil
    }
    func deliver(_ snapshot: DisplaySnapshot) { handler?(snapshot) }
}
