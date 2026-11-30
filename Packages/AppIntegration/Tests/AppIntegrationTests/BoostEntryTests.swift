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
        #expect(h.slider.smoothSets == [1.0])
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
        #expect(h.slider.smoothSets == [1.0])
    }

    @Test("기다리는 중 보통 끄기(releaseBoost)가 오면 미뤄 둔 apply를 취소한다")
    func resetWhileWaiting() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.milliseconds(100))
        h.controller.menuSliderMoved(to: 0.3)
        #expect(!h.controller.runner.hasPendingApply)
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(h.engine.count(.release) == 1)  // 메뉴로 내리는 것은 보통 끄기다(#97)
        #expect(h.engine.count(.reset) == 0)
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

/// #61, C2 Q3-3. 슬라이더를 쓴 직후(0.3초 안)에 온 `applyBoost`는 같은 배열이 아니어도 미룬다.
/// 키를 누른 채 1.0을 넘으면, 1.0을 쓴 다음 누름(약 33ms 뒤)의 `applyBoost`가 macOS 백라이트 램프와 겹치지 않게 한다.
@Suite("슬라이더를 쓴 직후의 apply")
@MainActor
struct ApplyAfterWriteTests {
    @Test("0.9375에서 위 키로 1.0을 쓰고 33ms 뒤 위 키: apply가 곧바로 불리지 않고, 쓰기 0.3초 뒤에 불린다")
    func nextKeyAfterReachingTopIsDeferred() async {
        let h = Harness(slider: 0.9375)
        await h.start()

        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.slider.smoothSets == [1.0])
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.engine.applied.isEmpty)

        h.advance(.milliseconds(33))
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.controller.state == .boosting(position: 1.0625, hdrYielding: false))
        #expect(h.engine.applied.isEmpty)  // 곧바로 부르지 않았다
        #expect(h.controller.runner.hasPendingApply)
        #expect(h.slider.smoothSets == [1.0])  // 슬라이더는 다시 쓰지 않는다

        h.advance(.milliseconds(250))  // 쓴 지 283ms
        #expect(h.engine.applied.isEmpty)
        h.advance(.milliseconds(60))  // 쓴 지 343ms. 슬라이더는 맨 위로 읽힌다
        #expect(h.engine.applied == [h.nits(at: 1.0625)])
        #expect(!h.controller.runner.hasPendingApply)
    }

    @Test("0.3초와 1초는 마지막 쓰기부터 센다. 미룬 시각부터가 아니다")
    func countsFromLastWrite() async {
        let h = Harness(slider: 0.9375)
        await h.start()
        _ = h.press(.up)
        h.flush()
        h.advance(.milliseconds(200))  // 쓴 지 200ms
        _ = h.press(.up)
        h.flush()
        #expect(h.engine.applied.isEmpty)
        h.advance(.milliseconds(100))  // 쓴 지 300ms, 미룬 지 100ms. 쓰기부터 세므로 이 안에 불린다
        #expect(h.engine.applied == [h.nits(at: 1.0625)])
    }

    @Test("마지막 쓰기부터 1초 안에 슬라이더가 맨 위로 읽히지 않으면 슬라이더 값으로 부스트를 끝낸다")
    func givesUpOneSecondAfterLastWrite() async {
        let h = Harness(slider: 0.9375)
        await h.start()
        _ = h.press(.up)
        h.flush()
        h.advance(.milliseconds(100))
        _ = h.press(.up)  // 이 키를 판단할 때는 슬라이더가 1.0이다
        h.slider.value = 0.5  // 그 뒤 다른 곳(제어 센터)에서 내렸다
        h.flush()
        h.advance(.milliseconds(850))  // 쓴 지 950ms
        #expect(h.controller.engineStatus == .boosting)
        h.advance(.milliseconds(100))  // 쓴 지 1050ms
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: 0.5))
    }

    @Test("마지막 쓰기에서 0.3초가 지난 뒤에 온 applyBoost는 곧바로 부른다")
    func appliesImmediatelyAfterSettleDelay() async {
        let h = Harness(slider: 0.9375)
        await h.start()
        _ = h.press(.up)
        h.flush()
        h.advance(.milliseconds(400))
        _ = h.press(.up)
        h.flush()
        #expect(h.engine.applied == [h.nits(at: 1.0625)])
        #expect(!h.controller.runner.hasPendingApply)
    }

    @Test("쓰기가 없었던 applyBoost(슬라이더가 이미 1.0)는 곧바로 부른다")
    func appliesImmediatelyWithoutWrite() async {
        let h = Harness(slider: 1.0)
        await h.start()
        _ = h.press(.up)
        h.flush()
        #expect(h.engine.applied == [h.nits(at: 1.0625)])
        #expect(h.slider.smoothSets.isEmpty)
    }

    @Test("미룬 apply가 있는 동안 온 applyBoost는 목표만 바꾼다. apply는 한 번이다")
    func keysWhileDeferredOnlyChangeTarget() async {
        let h = Harness(slider: 0.9375)
        await h.start()
        _ = h.press(.up)
        h.flush()
        h.advance(.milliseconds(33))
        _ = h.press(.up)
        h.flush()
        h.advance(.milliseconds(33))
        _ = h.press(.up)
        h.flush()
        h.advance(.milliseconds(300))
        #expect(h.engine.applied == [h.nits(at: 1.125)])
    }
}

/// Issue 테스트 4. 부스트 → 1.0 아래(Q5): 슬라이더 쓰기가 reset·release보다 먼저
@Suite("부스트에서 1.0 아래로")
@MainActor
struct LeaveBoostOrderTests {
    @Test("슬라이더를 쓰고(set) 나서 엔진을 release한다(보통 끄기, #97)")
    func sliderBeforeReset() async throws {
        let h = Harness(slider: 0.5)
        await h.start()
        h.boost(to: 1.5)
        #expect(h.engine.count(.reset) == 0)

        h.controller.menuSliderMoved(to: 0.5)
        let set = try #require(h.log.index(of: "slider.setSmoothly(0.5)"))
        let release = try #require(h.log.index(of: "engine.release"))
        #expect(set < release)
        #expect(h.engine.count(.reset) == 0)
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
        // 보통 끄기도 같은 짝이면 슬라이더를 먼저 쓴다(#97)
        #expect(BrightnessActionRunner.reordered([.releaseBoost, .setSystemBrightness(0.5)])
            == [.setSystemBrightness(0.5), .releaseBoost])
        #expect(BrightnessActionRunner.reordered([.releaseBoost, .showOSD(position: 1.0)])
            == [.releaseBoost, .showOSD(position: 1.0)])
        #expect(BrightnessActionRunner.reordered([.releaseBoost]) == [.releaseBoost])
    }

    @Test("이렇게 하면 reset이 슬라이더를 되돌리지 않는다: 쓴 값이 그대로 남는다")
    func sliderStaysAtWrittenValue() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.menuSliderMoved(to: 0.25)
        h.advance(.seconds(2))
        #expect(h.slider.value == 0.25)
        #expect(h.slider.smoothSets.last == 0.25)
    }
}
