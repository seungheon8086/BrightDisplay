import BoostEngines
import BrightnessCore
import Testing
@testable import AppIntegration

/// Issue 테스트 3. 부스트 진입(Q4): apply가 슬라이더 맨 위 + 0.3초 뒤에 불리고, 기다리는 중 새 목표·reset이 반영된다. 1초 넘으면 사건.
@Suite("부스트 진입 기다리기")
@MainActor
struct BoostEntryTests {
    @Test("슬라이더를 1.0으로 쓰고, apply는 0.3초 뒤에 부른다")
    func appliesAfterSettleDelay() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.menuSliderMoved(to: 1.5)
        #expect(h.slider.sets == [1.0])
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.runner.hasPendingApply)
        #expect(h.controller.engineStatus == .boosting)

        h.advance(.milliseconds(250))
        #expect(h.engine.applied.isEmpty)  // 슬라이더는 이미 1.0으로 읽히지만 0.3초가 안 지났다
        h.advance(.milliseconds(50))
        #expect(h.engine.applied == [h.nits(at: 1.5)])
        #expect(!h.controller.runner.hasPendingApply)
    }

    @Test("슬라이더가 맨 위로 읽히지 않으면 apply하지 않고, 1초가 지나면 슬라이더 값으로 부스트를 끝낸다")
    func givesUpAfterOneSecond() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.slider.ignoresSet = true
        h.controller.menuSliderMoved(to: 1.5)

        h.advance(.milliseconds(950))
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.engineStatus == .boosting)

        h.advance(.milliseconds(100))
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.engine.count(.reset) == 1)
        #expect(!h.controller.runner.hasPendingApply)
    }

    @Test("늦게라도 맨 위가 되면 그다음 확인에서 apply한다")
    func appliesWhenSliderArrivesLate() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.slider.ignoresSet = true
        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.milliseconds(600))
        #expect(h.engine.applied.isEmpty)
        h.slider.value = 1.0
        h.advance(.milliseconds(50))
        #expect(h.engine.applied == [h.nits(at: 1.5)])
    }

    @Test("기다리는 중 새 목표가 오면 목표만 바꾼다. 슬라이더는 다시 쓰지 않고 apply는 한 번이다")
    func newTargetWhileWaiting() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.milliseconds(100))
        h.controller.menuSliderMoved(to: 1.8)
        h.advance(.milliseconds(250))
        #expect(h.engine.applied == [h.nits(at: 1.8)])
        #expect(h.slider.sets == [1.0])
    }

    @Test("기다리는 중 reset이 오면 미뤄 둔 apply를 취소한다")
    func resetWhileWaiting() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.milliseconds(100))
        h.controller.menuSliderMoved(to: 0.3)
        #expect(!h.controller.runner.hasPendingApply)
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(h.engine.count(.reset) == 1)
        #expect(h.controller.state == .normal(position: 0.3))
    }

    @Test("긴급 해제도 기다리는 apply를 취소한다")
    func emergencyWhileWaiting() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.menuSliderMoved(to: 1.5)
        h.controller.emergencyRelease()
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(h.engine.count(.reset) >= 1)
    }

    @Test("미뤄 둔 apply가 sliderNotAtTop이면 기다리기를 이어 간다")
    func sliderNotAtTopKeepsWaiting() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.engine.applyError = .unavailable(.sliderNotAtTop)
        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.milliseconds(300))
        #expect(h.engine.applied.count == 1)
        #expect(h.controller.engineStatus == .boosting)  // 끝내지 않았다
        #expect(h.controller.runner.hasPendingApply)

        h.engine.applyError = nil
        h.advance(.milliseconds(50))
        #expect(h.engine.applied.count == 2)
        #expect(!h.controller.runner.hasPendingApply)
        #expect(h.controller.engineStatus == .boosting)
    }

    @Test("sliderNotAtTop이 1초 넘게 이어지면 슬라이더 값으로 부스트를 끝낸다")
    func sliderNotAtTopGivesUp() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.engine.applyError = .unavailable(.sliderNotAtTop)
        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.seconds(2))
        #expect(h.engine.applied.count >= 2)
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.engine.count(.reset) >= 1)
        #expect(!h.controller.runner.hasPendingApply)
    }

    @Test("미루지 않은 apply가 sliderNotAtTop이면 지금 슬라이더 값으로 부스트를 끝낸다")
    func sliderNotAtTopWithoutWaiting() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.engine.applyError = .unavailable(.sliderNotAtTop)
        h.engine.onApply = { [h] _ in h.slider.value = 0.625 }  // 그 사이 사용자가 내렸다
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.controller.state == .normal(position: 0.625))
    }

    @Test("슬라이더를 이미 1.0에서 시작하면 기다리지 않고 바로 apply한다")
    func noWaitWhenAlreadyAtTop() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.controller.menuSliderMoved(to: 1.5)
        #expect(h.engine.applied == [h.nits(at: 1.5)])
        #expect(!h.controller.runner.hasPendingApply)
    }
}

/// Issue 테스트 4. 부스트 → 1.0 아래(Q5): 슬라이더 쓰기가 reset보다 먼저
@Suite("부스트에서 1.0 아래로")
@MainActor
struct LeaveBoostOrderTests {
    @Test("슬라이더를 쓰고(set) 나서 엔진을 reset한다")
    func sliderBeforeReset() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.boost(to: 1.5)
        #expect(h.engine.count(.reset) == 0)

        h.controller.menuSliderMoved(to: 0.5)
        let set = h.log.index(of: "slider.set(0.5)")
        let reset = h.log.index(of: "engine.reset")
        #expect(set != nil && reset != nil)
        #expect(set! < reset!)
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.slider.value == 0.5)
    }

    @Test("reset 뒤 슬라이더 쓰기 짝만 바꾸고, 다른 순서는 그대로 둔다")
    func reorderingRule() {
        typealias A = BrightnessAction
        #expect(BrightnessActionRunner.reordered([.resetBoost, .setSystemBrightness(0.5)])
            == [.setSystemBrightness(0.5), .resetBoost])
        #expect(BrightnessActionRunner.reordered([.resetBoost, .setSystemBrightness(0.5), .notify(.engineFailed)])
            == [.setSystemBrightness(0.5), .resetBoost, .notify(.engineFailed)])
        // 사이에 다른 할 일이 있으면 짝이 아니다
        #expect(BrightnessActionRunner.reordered([.resetBoost, .showOSD(position: 0.5), .setSystemBrightness(0.5)])
            == [.resetBoost, .showOSD(position: 0.5), .setSystemBrightness(0.5)])
        // 슬라이더를 먼저 쓰는 배열(부스트 진입)은 그대로다
        #expect(BrightnessActionRunner.reordered([.setSystemBrightness(1.0), .applyBoost(nits: 600)])
            == [.setSystemBrightness(1.0), .applyBoost(nits: 600)])
        #expect(BrightnessActionRunner.reordered([]) == [])
        #expect(BrightnessActionRunner.reordered([.resetBoost]) == [.resetBoost])
    }

    @Test("이렇게 하면 reset이 슬라이더를 되돌리지 않는다: 쓴 값이 그대로 남는다")
    func sliderStaysAtWrittenValue() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.menuSliderMoved(to: 0.25)
        h.advance(.seconds(2))
        #expect(h.slider.value == 0.25)
        #expect(h.slider.sets.last == 0.25)
    }
}
