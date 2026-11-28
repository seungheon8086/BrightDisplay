import Foundation
import IOKit.pwr_mgt

/// 묶음이 도는 동안 화면이 꺼지지 않게 한다. (#88)
/// 화면 꺼짐 방지 assertion(IOPMAssertion)을 잡고, 10초마다 사용자 활동을 알려 화면 보호기·잠금도 막는다.
/// 공개 API(IOKit 전원 관리)만 쓴다. `release()`나 프로세스 종료 때 놓인다.
final class RampWakeLock: @unchecked Sendable {
    static let activityInterval: DispatchTimeInterval = .seconds(10)

    private let lock = NSLock()
    private var displayAssertion: IOPMAssertionID = 0
    private var activityAssertion: IOPMAssertionID = 0
    private var timer: DispatchSourceTimer?
    private let reason: String

    private init(reason: String) {
        self.reason = reason
    }

    /// 잡지 못하면 이유를 돌려준다.
    static func acquire(reason: String) -> Result<RampWakeLock, ProbeFailure> {
        let wake = RampWakeLock(reason: reason)
        let status = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &wake.displayAssertion
        )
        guard status == kIOReturnSuccess else {
            return .failure(ProbeFailure("화면 꺼짐 방지를 잡지 못함 (IOReturn \(status))"))
        }
        wake.declareActivity()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "probe.ramp.wakelock"))
        timer.schedule(deadline: .now() + activityInterval, repeating: activityInterval)
        timer.setEventHandler { [wake] in wake.declareActivity() }
        wake.timer = timer
        timer.resume()
        return .success(wake)
    }

    /// 놓는다. 여러 번 불러도 안전하다.
    func release() {
        lock.withLock {
            timer?.cancel()
            timer = nil
            if displayAssertion != 0 {
                IOPMAssertionRelease(displayAssertion)
                displayAssertion = 0
            }
            if activityAssertion != 0 {
                IOPMAssertionRelease(activityAssertion)
                activityAssertion = 0
            }
        }
    }

    private func declareActivity() {
        lock.withLock {
            // 놓은 뒤에 타이머가 한 번 더 불려도 새 assertion을 만들지 않는다.
            guard displayAssertion != 0 else { return }
            _ = IOPMAssertionDeclareUserActivity(reason as CFString, kIOPMUserActiveLocal, &activityAssertion)
        }
    }
}
