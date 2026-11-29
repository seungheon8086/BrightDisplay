@testable import SystemBridge

@MainActor
final class FakeFramebuffer: FramebufferAccess {
    var level: Double?
    var cap: Double?
    init(level: Double?, cap: Double?) {
        self.level = level
        self.cap = cap
    }
    func read(_ key: FramebufferKey) throws(FramebufferError) -> Double {
        guard let value = key == .level ? level : cap else { throw .unreadable(key) }
        return value
    }
    func write(_ key: FramebufferKey, nits: Double) throws(FramebufferError) {}
}

@MainActor
final class FakeSlider: SliderAccess {
    var position: Float? = 1
    func canChange() -> Bool { true }
    func get() throws(SliderError) -> Float {
        guard let position else { throw .callFailed(symbol: "get", status: -1) }
        return position
    }
    func set(_ value: Float) throws(SliderError) {}
    func setSmoothly(_ target: Float) throws(SliderError) -> SliderWriteMode { .smooth }
}

@MainActor
final class FakeScreen: ScreenHeadroomReading {
    var headroom: Double? = 1.2
    func currentHeadroom() -> Double? { headroom }
}

/// 읽기를 바로 끝내지 않고 모아 둔다. 테스트가 `finish`로 끝낸다(다른 큐에서 늦게 오는 것을 흉내).
@MainActor
final class FakeCoreBrightness: CoreBrightnessStatusReading {
    private var pending: [@MainActor (Result<CoreBrightnessStatus, DisplayBrightnessCapError>) -> Void] = []
    private(set) var readCount = 0
    var pendingCount: Int { pending.count }

    func read(completion: @escaping @MainActor (Result<CoreBrightnessStatus, DisplayBrightnessCapError>) -> Void) {
        readCount += 1
        pending.append(completion)
    }

    func finish(_ result: Result<CoreBrightnessStatus, DisplayBrightnessCapError>) {
        guard !pending.isEmpty else { return }
        pending.removeFirst()(result)
    }
}

/// 손으로 움직이는 시계
@MainActor
final class ManualClock {
    var now = ContinuousClock.now
    func advance(_ duration: Duration) { now += duration }
}
