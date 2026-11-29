import SystemBridge
import Testing
@testable import AppIntegration

/// 0–100% 슬라이더를 macOS 키처럼 부드럽게 쓴다 (#91). 러너는 `set`이 아니라 `setSmoothly`로 쓴다.
@Suite("슬라이더 부드럽게 쓰기")
@MainActor
struct SmoothSliderTests {
    @Test("메뉴 슬라이더를 움직이면 setSmoothly(x)를 부르고 set은 부르지 않는다")
    func menuSliderUsesSmooth() async {
        let h = Harness(slider: 0.5)
        await h.start()

        h.controller.menuSliderMoved(to: 0.25)
        #expect(h.slider.smoothSets == [0.25])
        #expect(h.slider.sets.isEmpty)
        #expect(h.controller.state == .normal(position: 0.25))
    }

    @Test("밝기 키도 setSmoothly를 쓴다")
    func keyUsesSmooth() async {
        let h = Harness(slider: 0.5)
        await h.start()

        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.slider.smoothSets == [0.5625])
        #expect(h.slider.sets.isEmpty)
    }

    @Test("앱 시작 밝기(full)도 setSmoothly를 쓰고 set은 부르지 않는다")
    func startBrightnessUsesSmooth() async {
        let h = Harness(slider: 0.4, stored: AppSettings(startBrightness: .full))
        await h.start()
        #expect(h.slider.smoothSets == [1.0])
        #expect(h.slider.sets.isEmpty)
    }

    @Test("바로 쓰기로 물러나도(.instant) 값은 쓴 것이라 흐름이 그대로 이어진다")
    func instantFallbackStillCountsAsWritten() async {
        let h = Harness(slider: 0.9375)
        h.slider.smoothMode = .instant(.smoothUnavailable)
        await h.start()

        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.slider.smoothSets == [1.0])
        #expect(h.controller.state == .normal(position: 1.0))

        // 쓴 직후의 applyBoost를 미루는 규칙(settleDelay)이 물러난 쓰기에도 같다
        h.advance(.milliseconds(33))
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.runner.hasPendingApply)
    }

    @Test("부드러운 쓰기가 오류를 던지면 쓰지 못한 것으로 다룬다 (기존 쓰기 실패와 같은 길)")
    func writeFailureIsHandled() async {
        let h = Harness(slider: 0.5, sliderSetFails: true)
        await h.start()
        h.controller.menuSliderMoved(to: 0.25)
        #expect(h.slider.smoothSets == [0.25])
        #expect(h.slider.sets.isEmpty)
    }
}

@Suite("물러남 로그: 처음 한 번만 notice")
struct FirstTimeFlagTests {
    @Test("처음만 true, 그 뒤로는 false")
    func onlyFirstIsTrue() {
        var flag = FirstTimeFlag()
        let results = [flag.takeFirst(), flag.takeFirst(), flag.takeFirst()]
        #expect(results == [true, false, false])
    }

    @Test("플래그는 값 타입이라 따로 만들면 다시 처음이다")
    func independentFlags() {
        var a = FirstTimeFlag()
        var b = FirstTimeFlag()
        let first = (a.takeFirst(), b.takeFirst())
        #expect(first == (true, true))
    }
}
