import BoostEngines
import Foundation

/// 시계와 예약. 실제는 `TimerScheduler`, 테스트는 손으로 움직이는 가짜로 바꾼다.
/// 기다리기(Q4)·종료 대기(Q12-2)·"다음 메인 루프 차례"에 미루기(Q3)가 모두 이것으로 한다.
/// 예약 핸들은 BoostEngines의 `ScheduledWork`를 그대로 쓴다.
@MainActor
public protocol AppScheduler: AnyObject {
    func now() -> ContinuousClock.Instant
    /// `delay` 뒤 메인 액터에서 `work`를 한 번 부른다. `.zero`는 다음 메인 루프 차례다.
    func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork
}

/// 메인 실행 루프의 일회용 타이머. `.common` 모드라 `terminateLater` 대기 중에도 돈다.
@MainActor
public final class TimerScheduler: AppScheduler {
    public init() {}

    public func now() -> ContinuousClock.Instant { .now }

    public func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
        TimerWork(after: delay, work)
    }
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
