import BrightnessCore
import SystemBridge
import Testing
@testable import AppIntegration

/// Issue 테스트 2. 키 판단: 일반 구간 넘김, 1.0에서 위 삼킴, 막는 이유 있으면 넘김, 부스트 중 위·아래 삼킴.
/// 처리 함수 안에서는 엔진·슬라이더 쓰기를 부르지 않는다 (Q3).
@Suite("밝기 키 판단")
@MainActor
struct KeyJudgementTests {
    @Test("일반 구간의 키는 macOS에 넘기고, 상태 머신에 넣지 않는다")
    func normalPasses() async {
        let h = Harness(slider: 0.5)
        await h.start()
        let before = h.engine.calls
        #expect(h.press(.up) == .pass)
        #expect(h.press(.down) == .pass)
        h.flush()
        #expect(h.engine.calls == before)
        #expect(h.slider.sets.isEmpty)
        #expect(h.controller.state == .normal(position: 0.5))
    }

    @Test("100%에서 위 키는 삼킨다. 처리 함수 안에서는 엔진·슬라이더 쓰기가 0이고, 미룬 일을 흘려보낸 뒤에 생긴다")
    func upAtTopSwallowed() async {
        let h = Harness(slider: 1.0)
        await h.start()
        let engineCalls = h.engine.calls.count
        let sliderWrites = h.slider.sets.count

        #expect(h.press(.up) == .swallow)
        // 처리 함수 안: 아무것도 부르지 않았다
        #expect(h.engine.calls.count == engineCalls)
        #expect(h.slider.sets.count == sliderWrites)
        #expect(h.controller.state == .normal(position: 1.0))

        h.flush()
        #expect(h.controller.state == .boosting(position: 1.0625, hdrYielding: false))
        #expect(h.engine.applied == [h.nits(at: 1.0625)])
        #expect(h.slider.sets.isEmpty)  // 슬라이더는 이미 1.0이다
    }

    @Test("슬라이더 Float 값이 0.99999994로 와도 위 키가 삼켜진다. 슬라이더를 1.0으로 쓰고 apply는 미룬다")
    func floatJitterSwallowed() async {
        let h = Harness(slider: Float(1).nextDown)
        await h.start()
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.controller.state == .boosting(position: 1.0625, hdrYielding: false))
        #expect(h.slider.sets == [1.0])
        #expect(h.engine.applied.isEmpty)
        h.advance(.milliseconds(300))
        #expect(h.engine.applied == [h.nits(at: 1.0625)])
    }

    @Test("100% 아래에서 100%에 닿는 위 키는 넘긴다")
    func reachingTopPasses() async {
        let h = Harness(slider: 0.9375)
        await h.start()
        #expect(h.press(.up) == .pass)
        h.flush()
        #expect(h.controller.state == .normal(position: 0.9375))
    }

    @Test("엔진을 쓸 수 없으면 100%에서 위 키도 넘기고, 알림만 보인다")
    func blockedByEngineUnavailable() async {
        let h = Harness(slider: 1.0, availability: .unavailable(.capUnreadable))
        await h.start()
        #expect(h.press(.up) == .pass)
        h.flush()
        #expect(h.controller.latestNotice == .brightness(.engineUnavailable))
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: 1.0))
    }

    @Test("자동 밝기가 막는 이유면 넘기고 알림만 보인다. 따름을 켜면 삼킨다")
    func blockedByAutoBrightness() async {
        let blocked = Harness(slider: 1.0, autoBrightness: true)
        await blocked.start()
        #expect(blocked.press(.up) == .pass)
        blocked.flush()
        #expect(blocked.controller.latestNotice == .brightness(.autoBrightnessOn))

        let follows = Harness(slider: 1.0, stored: AppSettings(followsSystemAutoBrightness: true), autoBrightness: true)
        await follows.start()
        #expect(follows.press(.up) == .swallow)
    }

    @Test("막는 이유 알림은 키를 누르고 있어도 2초 안에 다시 띄우지 않는다")
    func blockerNoticeThrottled() async {
        let h = Harness(slider: 1.0, availability: .unavailable(.capUnreadable))
        await h.start()
        _ = h.press(.up)
        h.flush()
        h.advance(.seconds(1))
        _ = h.press(.up)  // 반복
        h.flush()
        h.advance(.milliseconds(2100))  // 처음 알림으로부터 3.1초
        #expect(!h.controller.isNoticeFlashing)  // 두 번째가 다시 띄웠다면 4초까지 켜져 있다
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
        #expect(h.engine.count(.reset) == 1)
        #expect(h.slider.sets.isEmpty)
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
        #expect(h.press(.down) == .pass)
        #expect(h.controller.position == 0.75)
    }

    @Test("종료 중에는 키를 넘긴다")
    func shuttingDownPasses() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.controller.shutDown {}
        #expect(h.keys.stopCount == 1)
        #expect(h.press(.up) == .pass)  // 탭이 내려가 처리 함수가 없다
    }
}
