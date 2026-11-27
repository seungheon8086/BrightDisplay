import BrightnessCore
import Foundation
import SystemBridge

/// 밝기 키 판단 (R6 C1 Q3)
///
/// 탭 처리 함수는 50ms 안에 답해야 한다(`BrightnessKeyTap.slowHandlerThreshold`). 그래서 이 안에서는 **계산만** 한다:
/// - 하는 것: 일반 상태에서 슬라이더를 한 번 읽어(`get`) `systemBrightnessChanged`를 상태 머신에 넣고, 판단한다.
/// - 하지 않는 것: 엔진 `apply`/`reset`/`probe`, 슬라이더 `set`. 삼킨 키와 미리 데우기는 다음 메인 루프 차례로 미룬다.
///
/// 밝기 키는 늘 앱이 받는다(FR-4). macOS에 넘기는 때는 예외뿐이다: 종료 중, 일시 정지, 슬라이더를 읽거나 쓸 수 없음,
/// 잠금·잠자기 이유가 걸림, 수식키 조합(없음과 Option+Shift 말고).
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
        cancelPendingRestore("밝기 키를 누름")
        let began = scheduler.now()
        let (disposition, why) = judgeKey(event)
        let micros = Int((scheduler.now() - began).components.attoseconds / 1_000_000_000_000)
        AppLog.keys.info("키 \(String(describing: event.direction), privacy: .public) fine=\(event.isFine, privacy: .public) → \(disposition == .swallow ? "삼킴" : "넘김", privacy: .public) (\(why, privacy: .public), 처리 \(micros, privacy: .public)µs)")
        return disposition
    }

    private func judgeKey(_ event: BrightnessKeyEvent) -> (KeyDisposition, String) {
        // 앱이 처리하지 않고 macOS에 넘기는 경우 (FR-4, C2 Q3-2). 상태 머신에 넣지 않는다.
        if isShuttingDown { return (.pass, "종료 중") }
        if case .paused = machine.state { return (.pass, "일시 정지") }
        if !sliderIsUsable { return (.pass, "슬라이더를 쓸 수 없음") }
        // 잠금·잠자기 이유가 하나라도 걸려 있으면 앱 OSD가 보이지 않으므로 macOS에 맡긴다. 일반 상태도 같다.
        if !sleepReasons.isEmpty { return (.pass, "잠금·잠자기 이유 \(sleepReasons.active.count)개") }
        // fn은 내장 키보드에서 밝기 키에 함께 올 수 있어 세지 않는다(`isFine`과 같은 기준).
        // 아무것도 없거나 Option+Shift만 앱이 받는다. 그 밖의 조합(Option만 = 디스플레이 설정 열기 등)은 macOS 몫이다.
        let modifiers = event.modifiers.subtracting(.function)
        guard modifiers.isEmpty || event.isFine else { return (.pass, "수식키 조합") }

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
        guard let value = runner.currentSliderValue() else { return (.pass, "슬라이더를 읽을 수 없음") }
        let actions = machine.handle(.systemBrightnessChanged(to: value))
        syncFromMachine()
        if !actions.isEmpty {
            AppLog.keys.error("일반 상태인데 할 일이 나옴: \(String(describing: actions), privacy: .public)")
            deferToNextTurn { [weak self] in self?.runner.run(actions) }
        }
        guard case .normal(let position) = machine.state,
              let next = nextPosition(from: position, direction: EventTranslation.direction(event.direction), fine: event.isFine)
        else {
            return (.pass, "위치를 계산할 수 없음")
        }

        // 앱이 받는다. 상태 머신이 슬라이더 쓰기·OSD·알림을 낸다. 막는 이유가 있어 100% 위로 못 가는 경우도 같다(알림은 간격을 둔다).
        swallow(event)
        // 삼킨 키의 다음 위치가 1.0에 닿으면 곧 부스트할 수 있다. 미리 데운다 (Q6).
        // `position >= 1.0`으로 비교하지 않는다. 슬라이더 Float 값은 0.99999994처럼 올 수 있고, `nextPosition`이 1/64 칸으로 맞춰 준다.
        if next >= 1.0 {
            deferToNextTurn { [weak self] in self?.warmUp(.keyReachedTop) }
        }
        return (.swallow, next > 1.0 ? "100% 위로" : "100% 이하")
    }

    /// 삼킨 키는 다음 차례에 `.key` 사건으로 넣는다. 넘긴 키는 상태 머신에 넣지 않는다(macOS가 움직인다).
    private func swallow(_ event: BrightnessKeyEvent) {
        let translated = EventTranslation.event(for: event)
        deferToNextTurn { [weak self] in self?.send(translated) }
    }
}
