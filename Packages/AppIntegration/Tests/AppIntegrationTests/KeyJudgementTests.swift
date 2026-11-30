import BrightnessCore
import SystemBridge
import Testing
@testable import AppIntegration

/// 키 판단 (FR-4): 밝기 키는 늘 앱이 받는다. 수식키 조합과 예외(슬라이더 못 씀, 일시 정지, 종료 중, 잠금·잠자기)만 macOS에 넘긴다.
/// 처리 함수 안에서는 엔진·슬라이더 쓰기를 부르지 않는다 (Q3).
@Suite("밝기 키 판단")
@MainActor
struct KeyJudgementTests {
    @Test("100% 아래의 키(위·아래)도 삼킨다. 처리 함수 안에서는 슬라이더를 쓰지 않고, 다음 차례에 한 번씩 쓴다")
    func normalSwallowed() async {
        let h = Harness(slider: 0.5)
        await h.start()
        let before = h.engine.calls

        #expect(h.press(.up) == .swallow)
        #expect(h.slider.smoothSets.isEmpty)  // 처리 함수 안: 아무것도 쓰지 않았다
        #expect(h.controller.state == .normal(position: 0.5))
        h.flush()
        #expect(h.slider.smoothSets == [0.5625])
        #expect(h.controller.state == .normal(position: 0.5625))

        #expect(h.press(.down) == .swallow)
        h.flush()
        #expect(h.slider.smoothSets == [0.5625, 0.5])
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.engine.calls == before)  // 100% 아래에서는 엔진을 부르지 않는다
    }

    @Test("세밀 조절 키(Option+Shift)는 100% 아래에서도 삼키고 1/64만 움직인다")
    func fineSwallowedBelowTop() async {
        let h = Harness(slider: 0.5)
        await h.start()
        #expect(h.press(.up, modifiers: [.option, .shift]) == .swallow)
        h.flush()
        #expect(h.slider.smoothSets == [Float(0.5 + 1.0 / 64)])
        #expect(h.controller.position == 0.5 + 1.0 / 64)
    }

    @Test("삼킨 키가 상태 머신을 거치면 할 일 배열에 showOSD가 있다")
    func swallowedKeyProducesShowOSD() throws {
        // 실행기의 showOSD는 로그만 남긴다(PR 2가 앱 OSD를 잇는다). 그래서 배열은 상태 머신으로 직접 본다.
        func machine(position: Double, autoBrightnessOn: Bool = false, engineAvailable: Bool = true) throws -> BrightnessStateMachine {
            BrightnessStateMachine(
                n100: try NativeMaxNits(500), followsSystemAutoBrightness: false,
                systemBrightness: position, autoBrightnessOn: autoBrightnessOn, engineAvailable: engineAvailable
            )
        }
        func hasOSD(_ actions: [BrightnessAction], at position: Double) -> Bool {
            actions.contains(.showOSD(position: position))
        }
        var below = try machine(position: 0.5)
        #expect(hasOSD(below.handle(.key(.up, fine: false)), at: 0.5625))

        var top = try machine(position: 1.0)
        #expect(hasOSD(top.handle(.key(.up, fine: false)), at: 1.0625))

        var fine = try machine(position: 0.5)
        #expect(hasOSD(fine.handle(.key(.up, fine: true)), at: 0.5 + 1.0 / 64))

        var blocked = try machine(position: 1.0, autoBrightnessOn: true)
        let actions = blocked.handle(.key(.up, fine: false))
        #expect(hasOSD(actions, at: 1.0))
        #expect(actions.contains(.notify(.autoBrightnessOn)))
    }

    @Test("100%에서 위 키는 삼킨다. 처리 함수 안에서는 엔진·슬라이더 쓰기가 0이고, 미룬 일을 흘려보낸 뒤에 생긴다")
    func upAtTopSwallowed() async {
        let h = Harness(slider: 1.0)
        await h.start()
        let engineCalls = h.engine.calls.count
        let sliderWrites = h.slider.smoothSets.count

        #expect(h.press(.up) == .swallow)
        // 처리 함수 안: 아무것도 부르지 않았다
        #expect(h.engine.calls.count == engineCalls)
        #expect(h.slider.smoothSets.count == sliderWrites)
        #expect(h.controller.state == .normal(position: 1.0))

        h.flush()
        #expect(h.controller.state == .boosting(position: 1.0625, hdrYielding: false))
        #expect(h.engine.applied == [h.nits(at: 1.0625)])
        #expect(h.slider.smoothSets.isEmpty)  // 슬라이더는 이미 1.0이다
    }

    @Test("슬라이더 Float 값이 0.99999994로 와도 위 키가 삼켜진다. 슬라이더를 1.0으로 쓰고 apply는 미룬다")
    func floatJitterSwallowed() async {
        let h = Harness(slider: Float(1).nextDown)
        await h.start()
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.controller.state == .boosting(position: 1.0625, hdrYielding: false))
        #expect(h.slider.smoothSets == [1.0])
        #expect(h.engine.applied.isEmpty)
        h.advance(.milliseconds(300))
        #expect(h.engine.applied == [h.nits(at: 1.0625)])
    }

    @Test("100% 아래에서 100%에 닿는 위 키는 삼키고, 다음 차례에 슬라이더를 1.0으로 쓴다. 엔진은 부르지 않는다")
    func reachingTopSwallowed() async {
        let h = Harness(slider: 0.9375)
        await h.start()
        let applied = h.engine.applied.count
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.slider.smoothSets == [1.0])
        #expect(h.engine.applied.count == applied)
    }

    @Test("엔진을 쓸 수 없으면 100%에서 위 키도 삼키고, 알림이 보인다. 슬라이더와 엔진은 그대로다")
    func blockedByEngineUnavailable() async {
        let h = Harness(slider: 1.0, availability: .unavailable(.capUnreadable))
        await h.start()
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.controller.latestNotice == .brightness(.engineUnavailable))
        #expect(h.engine.applied.isEmpty)
        #expect(h.slider.smoothSets.isEmpty)
        #expect(h.controller.state == .normal(position: 1.0))
    }

    @Test("자동 밝기가 막는 이유면 삼키고 알림이 보인다. 따름을 켜면 삼키고 부스트한다")
    func blockedByAutoBrightness() async {
        let blocked = Harness(slider: 1.0, autoBrightness: true)
        await blocked.start()
        #expect(blocked.press(.up) == .swallow)
        blocked.flush()
        #expect(blocked.controller.latestNotice == .brightness(.autoBrightnessOn))
        #expect(blocked.controller.state == .normal(position: 1.0))
        #expect(blocked.engine.applied.isEmpty)

        let follows = Harness(slider: 1.0, stored: AppSettings(followsSystemAutoBrightness: true), autoBrightness: true)
        await follows.start()
        #expect(follows.press(.up) == .swallow)
        follows.flush()
        #expect(follows.controller.state == .boosting(position: 1.0625, hdrYielding: false))
    }

    @Test("막는 이유 알림은 키를 누르고 있어도 2초 안에 다시 띄우지 않는다")
    func blockerNoticeThrottled() async {
        let h = Harness(slider: 1.0, availability: .unavailable(.capUnreadable))
        await h.start()
        #expect(h.press(.up) == .swallow)
        h.flush()
        h.advance(.seconds(1))
        #expect(h.press(.up) == .swallow)  // 반복
        h.flush()
        h.advance(.milliseconds(2100))  // 처음 알림으로부터 3.1초
        #expect(!h.controller.isNoticeFlashing)  // 두 번째가 다시 띄웠다면 4초까지 켜져 있다
    }

    @Test("막는 이유 알림은 2초가 지나면 다시 띄운다")
    func blockerNoticeShownAgainAfterInterval() async {
        let h = Harness(slider: 1.0, autoBrightness: true)
        await h.start()
        #expect(h.press(.up) == .swallow)
        h.flush()
        h.advance(.milliseconds(2100))
        #expect(h.press(.up) == .swallow)
        h.flush()
        h.advance(.milliseconds(1500))  // 처음 알림으로부터 3.6초
        #expect(h.controller.isNoticeFlashing)  // 두 번째가 2.1초에 다시 띄워 5.1초까지 켜져 있다
        #expect(h.controller.latestNotice == .brightness(.autoBrightnessOn))
    }

    @Test("다른 막는 이유는 2초 안이어도 따로 띄운다")
    func differentBlockerNotThrottled() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.controller.noticeFromMachine(.autoBrightnessOn)
        h.advance(.seconds(1))
        h.controller.noticeFromMachine(.engineUnavailable)
        #expect(h.controller.latestNotice == .brightness(.engineUnavailable))
        h.advance(.milliseconds(2500))  // 처음 알림으로부터 3.5초
        #expect(h.controller.isNoticeFlashing)  // 두 번째가 4초까지 켜 둔다
    }

    @Test("엔진 오류와 긴급 해제 알림은 2초 안에도 늘 띄운다", arguments: [BrightnessNotice.engineFailed, .emergencyReleased])
    func nonBlockerNoticeAlwaysShown(notice: BrightnessNotice) async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.controller.noticeFromMachine(notice)
        h.advance(.seconds(1))
        h.controller.noticeFromMachine(notice)
        h.advance(.milliseconds(2500))  // 처음 알림으로부터 3.5초
        #expect(h.controller.isNoticeFlashing)  // 두 번째가 다시 띄웠다
    }

    @Test("부스트 중에는 위·아래 모두 삼키고, 다음 차례에 한 칸씩 움직인다")
    func boostingSwallowsBoth() async {
        let h = Harness(slider: 1.0)
        await h.start()
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.controller.position == 1.125)
        let applied = h.engine.applied.count

        #expect(h.press(.down) == .swallow)
        // 처리 함수 안에서는 아무것도 안 했다
        #expect(h.engine.applied.count == applied)
        #expect(h.controller.position == 1.125)
        h.flush()
        #expect(h.controller.position == 1.0625)

        #expect(h.press(.down) == .swallow)
        h.flush()
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.engine.count(.release) == 1)  // 키로 100%: 보통 끄기(#97)
        #expect(h.engine.count(.reset) == 0)
        #expect(h.slider.smoothSets.isEmpty)
    }

    @Test("키를 빠르게 여러 번 눌러도 순서대로 한 칸씩 처리한다")
    func rapidKeysKeepOrder() async {
        let h = Harness(slider: 1.0)
        await h.start()
        #expect(h.press(.up) == .swallow)
        #expect(h.press(.up) == .swallow)
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.controller.position == 1.1875)
        #expect(h.engine.applied == [1.0625, 1.125, 1.1875].map { h.nits(at: $0) })
    }

    @Test("Option+Shift는 세밀 조절이다. fn이 함께 와도 같다")
    func fineKey() async {
        let plain = Harness(slider: 1.0)
        await plain.start()
        #expect(plain.press(.up, modifiers: [.option, .shift]) == .swallow)
        plain.flush()
        #expect(plain.controller.position == 1.0 + 1.0 / 64)

        let withFn = Harness(slider: 1.0)
        await withFn.start()
        #expect(withFn.press(.up, modifiers: [.option, .shift, .function]) == .swallow)
        withFn.flush()
        #expect(withFn.controller.position == 1.0 + 1.0 / 64)
    }

    @Test("일시 정지 중에는 넘긴다")
    func pausedPasses() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.willSleep)
        #expect(h.controller.state == .paused(resumePosition: 1.5))
        #expect(h.press(.up) == .pass)
        #expect(h.press(.down) == .pass)
        h.flush()
        #expect(h.controller.state == .paused(resumePosition: 1.5))
    }

    @Test("일반 상태에서는 키를 받을 때마다 슬라이더를 읽어 상태 머신에 맞춘다")
    func readsSliderInNormalState() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.slider.value = 0.75  // Control Center로 바꿨다
        #expect(h.press(.down) == .swallow)
        #expect(h.controller.position == 0.75)  // 삼킨 키를 넣기 전에, 읽은 값으로 먼저 맞췄다
        h.flush()
        #expect(h.controller.position == 0.6875)
        #expect(h.slider.smoothSets == [0.6875])
    }

    @Test("종료 중에는 키를 넘긴다")
    func shuttingDownPasses() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.controller.shutDown {}
        #expect(h.keys.stopCount == 1)
        #expect(h.press(.up) == .pass)  // 탭이 내려가 처리 함수가 없다
    }

    // MARK: 수식키 (Q3-1)

    @Test("Option만, Control, Command, Shift만은 일반 상태에서 넘기고 상태 머신에 넣지 않는다",
          arguments: [
              BrightnessKeyModifiers.option, .control, .command, .shift,
              [.option, .control], [.option, .command], [.shift, .command], [.option, .shift, .control],
              [.function, .option], [.function, .control],
          ] as [BrightnessKeyModifiers])
    func otherModifiersPassInNormal(modifiers: BrightnessKeyModifiers) async {
        let h = Harness(slider: 0.5)
        await h.start()
        let before = h.engine.calls
        #expect(h.press(.up, modifiers: modifiers) == .pass)
        #expect(h.press(.down, modifiers: modifiers) == .pass)
        h.flush()
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.slider.smoothSets.isEmpty)
        #expect(h.engine.calls == before)
    }

    @Test("부스트 중에도 다른 수식키 조합은 넘기고 위치가 바뀌지 않는다",
          arguments: [
              BrightnessKeyModifiers.option, .control, .command, .shift, [.option, .control], [.function, .option],
          ] as [BrightnessKeyModifiers])
    func otherModifiersPassInBoost(modifiers: BrightnessKeyModifiers) async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        let applied = h.engine.applied.count
        #expect(h.press(.up, modifiers: modifiers) == .pass)
        #expect(h.press(.down, modifiers: modifiers) == .pass)
        h.flush()
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
        #expect(h.engine.applied.count == applied)
        #expect(h.engine.count(.reset) == 0)
    }

    @Test("fn만 함께 오면 일반 키로 본다. 부스트 중에도 같다")
    func functionAloneIsPlain() async {
        let h = Harness(slider: 0.5)
        await h.start()
        #expect(h.press(.up, modifiers: [.function]) == .swallow)
        h.flush()
        #expect(h.controller.position == 0.5625)

        let boosting = Harness(slider: 1.0)
        await boosting.start()
        boosting.boost(to: 1.5)
        #expect(boosting.press(.up, modifiers: [.function]) == .swallow)
        boosting.flush()
        #expect(boosting.controller.position == 1.5625)
    }

    @Test("부스트 중 Option+Shift는 세밀 조절로 삼킨다")
    func fineSwallowedInBoost() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        #expect(h.press(.down, modifiers: [.option, .shift]) == .swallow)
        h.flush()
        #expect(h.controller.position == 1.5 - 1.0 / 64)
    }

    // MARK: 예외 (Q3-2)

    @Test("슬라이더를 읽지 못하면 넘긴다. 상태 머신에 넣지 않는다")
    func sliderReadFailurePasses() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.slider.getFails = true
        #expect(h.press(.up) == .pass)
        h.flush()
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.slider.smoothSets.isEmpty)
    }

    @Test("슬라이더를 쓸 수 없는 Mac(내장 디스플레이 없음)이면 모든 키를 넘긴다")
    func noSliderPasses() async {
        let h = Harness(hasSlider: false)
        await h.start()
        #expect(h.press(.up) == .pass)
        #expect(h.press(.down) == .pass)
        #expect(h.press(.up, modifiers: [.option, .shift]) == .pass)
        h.flush()
        #expect(h.controller.state == .normal(position: 1.0))
    }

    @Test("시작 때 슬라이더를 읽지 못해 쓸 수 없다고 정해졌어도 모든 키를 넘긴다")
    func sliderUnusableFromStartPasses() async {
        let h = Harness(slider: 1.0, sliderGetFails: true)
        await h.start()
        #expect(h.press(.up) == .pass)
        h.flush()
        #expect(h.engine.applied.isEmpty)
    }

    @Test("잠금·잠자기 이유가 걸려 있으면 일반 상태에서도 넘긴다. 풀리면 다시 삼킨다",
          arguments: [SystemEvent.screenLocked, .screensDidSleep, .willSleep])
    func sleepReasonPassesInNormal(event: SystemEvent) async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.handle(event)
        #expect(h.press(.up) == .pass)
        #expect(h.press(.down, modifiers: [.option, .shift]) == .pass)
        h.flush()
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.slider.smoothSets.isEmpty)

        switch event {
        case .screenLocked: h.controller.handle(.screenUnlocked)
        case .screensDidSleep: h.controller.handle(.screensDidWake)
        default: h.controller.handle(.didWake)
        }
        await h.controller.wakeTask?.value
        #expect(h.press(.up) == .swallow)
    }

    @Test("이유가 겹쳐 하나만 풀려도 아직 걸려 있으면 넘긴다")
    func overlappingSleepReasonsStillPass() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.handle(.screensDidSleep)
        h.controller.handle(.screenLocked)
        h.controller.handle(.screensDidWake)  // 잠금은 아직
        await h.controller.wakeTask?.value
        #expect(h.press(.up) == .pass)
    }

    @Test("일시 정지 중에는 수식키 없이도 넘긴다(위·아래)")
    func pausedPassesBothDirections() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.screenLocked)
        #expect(h.press(.up) == .pass)
        #expect(h.press(.down, modifiers: [.option, .shift]) == .pass)
    }
}
