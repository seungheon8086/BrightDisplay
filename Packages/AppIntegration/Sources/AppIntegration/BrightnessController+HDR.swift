import Foundation

/// HDR 표시 범위 (FR-6, #84)
///
/// 부스트 중의 HDR 감지는 엔진이 한다(`engineStatus == .yieldedToHDR`). 여기는 **부스트 밖**에서 설정이 "항상"일 때만 `HDRWatcher`로 읽는다.
/// 읽는 규칙은 `updateHDRWatch()` 한 곳에 있다.
extension BrightnessController {
    /// 지금 읽지 말아야 하는 이유. 읽어도 되면 nil.
    private var hdrWatchBlocker: String? {
        if isShuttingDown { return "종료 시작" }
        if settings.hdrIndicator == .whileBoosting { return "설정이 부스트 중일 때만" }
        if case .boosting = machine.state { return "부스트 중(엔진이 읽음)" }
        if !sleepReasons.isEmpty { return "잠자기·잠금 이유 \(sleepReasons.active.count)개" }
        return nil
    }

    /// 규칙대로 읽기를 시작하거나 멈춘다. 이미 그 상태면 아무것도 하지 않는다.
    /// 조건이 다시 맞으면 `HDRWatcher.start`가 바로 한 번 읽고 이어서 0.5초마다 읽는다.
    func updateHDRWatch() {
        guard let hdrWatcher, hasStarted else { return }
        if let blocker = hdrWatchBlocker {
            if hdrWatcher.isRunning {
                hdrWatcher.stop()
                AppLog.hdr.notice("HDR 읽기 멈춤: \(blocker, privacy: .public)")
            }
            // `stop()`이 false를 알려 주지만, 처음부터 돌지 않은 채 값이 남았을 일을 막으려고 한 번 더 맞춘다.
            if hdrVisibleOutsideBoost { hdrVisibleOutsideBoost = false }
        } else if !hdrWatcher.isRunning {
            AppLog.hdr.notice("HDR 읽기 시작(\(Self.hdrIntervalMilliseconds, privacy: .public)ms마다)")
            hdrWatcher.start { [weak self] visible in
                guard let self, hdrVisibleOutsideBoost != visible else { return }
                hdrVisibleOutsideBoost = visible
                AppLog.hdr.notice("부스트 밖 HDR \(visible ? "보임" : "안 보임", privacy: .public)")
            }
        }
    }

    private static var hdrIntervalMilliseconds: Int { Int(HDRWatcher.interval.components.attoseconds / 1_000_000_000_000_000) }
}
