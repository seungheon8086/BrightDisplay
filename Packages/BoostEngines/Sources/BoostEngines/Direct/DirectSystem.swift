import CoreGraphics
import Foundation
import SystemBridge

/// 예약한 일. `cancel()` 뒤에는 불리지 않는다.
@MainActor
public protocol ScheduledWork: AnyObject {
    func cancel()
}

/// D 엔진이 쓰는 시스템. 실제는 `LiveDirectSystem`, 테스트는 가짜로 바꾼다. (R5 S0 B: 시스템 호출은 SystemBridge 안에 있다)
@MainActor
public protocol DirectSystem: AnyObject {
    func modelIdentifier() -> String?
    func builtInDisplay() -> CGDirectDisplayID?
    func makeFramebuffer() throws(FramebufferError) -> any FramebufferAccess
    func makeSlider(display: CGDirectDisplayID) throws(SliderError) -> any SliderAccess
    func makeSnapshotSource(framebuffer: any FramebufferAccess, slider: any SliderAccess) -> any SnapshotSource
    /// 프리셋 읽기·바꾸기. probe()가 하드웨어를 잡을 때 한 번 만든다. 던져도 probe() 결과는 바뀌지 않고 자동 전환만 못 쓴다(#104 S4).
    func makePresetAccess(display: CGDirectDisplayID) throws(DisplayPresetError) -> any DisplayPresetAccess
    /// probe()가 한 번 읽는다
    var coreBrightness: any CoreBrightnessStatusReading { get }
    /// `delay` 뒤 메인 액터에서 `work`를 한 번 부른다
    func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork
    func now() -> ContinuousClock.Instant
}

/// 실제 시스템. SystemBridge의 구현을 잇는다.
@MainActor
public final class LiveDirectSystem: DirectSystem {
    public let coreBrightness: any CoreBrightnessStatusReading = CoreBrightnessStatusReader()

    public init() {}

    public func modelIdentifier() -> String? { hardwareModelIdentifier() }
    public func builtInDisplay() -> CGDirectDisplayID? { builtInDisplayID() }
    public func makeFramebuffer() throws(FramebufferError) -> any FramebufferAccess { try RegistryFramebuffer() }
    public func makeSlider(display: CGDirectDisplayID) throws(SliderError) -> any SliderAccess {
        try DisplayServicesSlider(display: display)
    }

    public func makeSnapshotSource(framebuffer: any FramebufferAccess, slider: any SliderAccess) -> any SnapshotSource {
        PeriodicSnapshotSource(framebuffer: framebuffer, slider: slider, screen: BuiltInScreenHeadroom(), coreBrightness: CoreBrightnessStatusReader())
    }

    public func makePresetAccess(display: CGDirectDisplayID) throws(DisplayPresetError) -> any DisplayPresetAccess {
        try CoreDisplayPresetAccess(display: display)
    }

    public func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
        TimerWork(after: delay, work)
    }

    public func now() -> ContinuousClock.Instant { .now }
}

@MainActor
private final class TimerWork: ScheduledWork {
    private var timer: Timer?

    init(after delay: Duration, _ work: @escaping @MainActor () -> Void) {
        let (seconds, attoseconds) = delay.components
        let interval = TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
        let timer = Timer(timeInterval: interval, repeats: false) { _ in MainActor.assumeIsolated { work() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }
}
