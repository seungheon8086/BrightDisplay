import BrightnessCore
import Foundation
import SystemBridge

/// 밝기 키 판단 (R6 C1 Q3)
///
/// 탭 처리 함수는 50ms 안에 답해야 한다(`BrightnessKeyTap.slowHandlerThreshold`). 그래서 이 안에서는 **계산만** 한다:
/// - 하는 것: 일반 상태에서 슬라이더를 한 번 읽어(`get`) `systemBrightnessChanged`를 상태 머신에 넣고, 판단한다.
/// - 하지 않는 것: 엔진 `apply`/`reset`/`probe`, 슬라이더 `set`. 삼킨 키와 미리 데우기는 다음 메인 루프 차례로 미룬다.
extension BrightnessController {
    /// 키 입력을 받기 시작한다. 처리 함수와 상태 알림을 건다. 손쉬운 사용 권한이 없으면 시스템이 대화상자를 띄운다.
    func startKeyInput() {
        keyInput.onStatusChange = { [weak self] status in
            AppLog.keys.notice("키 입력 상태: \(String(describing: status), privacy: .public)")
            self?.keyStatus = status
        }
        let status = keyInput.start { [weak self] event in
            self?.handleKey(event) ?? .pass
        }
        keyStatus = status
        AppLog.keys.notice("키 입력 시작: \(String(describing: status), privacy: .public)")
    }

    /// 키 탭의 처리 함수. 테스트가 직접 부른다.
    func handleKey(_ event: BrightnessKeyEvent) -> KeyDisposition {
        let began = scheduler.now()
        let (disposition, why) = judgeKey(event)
        let micros = Int((scheduler.now() - began).components.attoseconds / 1_000_000_000_000)
        AppLog.keys.info("키 \(String(describing: event.direction), privacy: .public) fine=\(event.isFine, privacy: .public) → \(disposition == .swallow ? "삼킴" : "넘김", privacy: .public) (\(why, privacy: .public), 처리 \(micros, privacy: .public)µs)")
        return disposition
    }

    private func judgeKey(_ event: BrightnessKeyEvent) -> (KeyDisposition, String) {
        if isShuttingDown { return (.pass, "종료 중") }
        switch machine.state {
        case .paused:
            return (.pass, "일시 정지")
        case .boosting:
            swallow(event)
            return (.swallow, "부스트 중")
        case .normal:
            return judgeNormal(event)
        }
    }

    private func judgeNormal(_ event: BrightnessKeyEvent) -> (KeyDisposition, String) {
        // 일반 상태의 위치는 macOS 슬라이더다. macOS가 이 키를 처리하기 전 값을 읽어 상태 머신에 맞춘다 (R6 B §5.3).
        // 일반 상태에서는 할 일이 없다. 있다면 지금 하지 않고 미룬다.
        if let value = runner.currentSliderValue() {
            let actions = machine.handle(.systemBrightnessChanged(to: value))
            syncFromMachine()
            if !actions.isEmpty {
                AppLog.keys.error("일반 상태인데 할 일이 나옴: \(String(describing: actions), privacy: .public)")
                deferToNextTurn { [weak self] in self?.runner.run(actions) }
            }
        }
        guard case .normal(let position) = machine.state,
              let next = nextPosition(from: position, direction: EventTranslation.direction(event.direction), fine: event.isFine)
        else {
            return (.pass, "위치를 계산할 수 없음")
        }

        // `position >= 1.0`으로 비교하지 않는다. 슬라이더 Float 값은 0.99999994처럼 올 수 있고,
        // `nextPosition`이 1/64 칸으로 맞춰 준다.
        if next > 1.0 {
            if let blocker = machine.boostBlocker {
                // 막는 이유가 있으면 넘긴다. macOS가 맨 위 OSD를 보이고, 앱은 알림만 낸다.
                deferToNextTurn { [weak self] in self?.noticeBlockedKey(blocker) }
                return (.pass, "막는 이유 \(blocker)")
            }
            swallow(event)
            return (.swallow, "100% 위로")
        }
        // 넘긴 키의 다음 위치가 1.0에 닿으면 곧 부스트할 수 있다. 미리 데운다 (Q6).
        if next >= 1.0 {
            deferToNextTurn { [weak self] in self?.warmUp(.keyReachedTop) }
        }
        return (.pass, "100% 이하")
    }

    /// 삼킨 키는 다음 차례에 `.key` 사건으로 넣는다. 넘긴 키는 상태 머신에 넣지 않는다(macOS가 움직인다).
    private func swallow(_ event: BrightnessKeyEvent) {
        let translated = EventTranslation.event(for: event)
        deferToNextTurn { [weak self] in self?.send(translated) }
    }

    private func noticeBlockedKey(_ blocker: BrightnessNotice) {
        let now = scheduler.now()
        if latestNotice == .brightness(blocker), let last = lastBlockerNoticeAt, now - last < Self.blockerNoticeInterval { return }
        lastBlockerNoticeAt = now
        showNotice(.brightness(blocker))
    }
}
