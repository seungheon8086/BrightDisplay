import BrightnessCore
import SystemBridge
import Testing
@testable import AppIntegration

/// Issue 테스트 10. 권한 없음 → 메뉴 상태, 메뉴 열기 때 권한이 생겼으면 다시 시작
@Suite("키 권한")
@MainActor
struct PermissionTests {
    @Test("권한이 없으면 메뉴에 상태가 보이고, 키는 모두 macOS로 간다")
    func permissionDenied() async {
        let h = Harness(slider: 1.0)
        h.keys.startResult = .permissionDenied
        await h.start()
        #expect(h.controller.keyStatus == .permissionDenied)
        #expect(!h.keys.isListening)
        #expect(h.press(.up) == .pass)
        #expect(h.keys.startCount == 1)
    }

    @Test("메뉴를 열 때 권한이 아직 없으면 다시 시작하지 않는다(대화상자가 반복해서 뜨지 않는다)")
    func stillDenied() async {
        let h = Harness(slider: 1.0)
        h.keys.startResult = .permissionDenied
        await h.start()
        h.trusted.value = false
        h.controller.menuOpened()
        h.controller.menuOpened()
        #expect(h.keys.startCount == 1)
        #expect(h.controller.keyStatus == .permissionDenied)
    }

    @Test("메뉴를 열 때 권한이 생겼으면 다시 시작한다")
    func grantedLater() async {
        let h = Harness(slider: 1.0)
        h.keys.startResult = .permissionDenied
        await h.start()
        h.trusted.value = true
        h.keys.startResult = .running
        h.controller.menuOpened()
        #expect(h.keys.startCount == 2)
        #expect(h.controller.keyStatus == .running)
        #expect(h.press(.up) == .swallow)  // 이제 키를 받는다
    }

    @Test("탭이 스스로 내려가면 상태를 보이고, 메뉴를 열어도 자동으로 켜지 않으며, 다시 켜기로 켠다")
    func disabledThenRestart() async {
        let h = Harness(slider: 1.0)
        await h.start()
        #expect(h.controller.keyStatus == .running)
        h.keys.change(to: .disabled(.tooManyTimeouts))
        #expect(h.controller.keyStatus == .disabled(.tooManyTimeouts))
        h.controller.menuOpened()
        #expect(h.keys.startCount == 1)
        h.controller.restartKeyInput()
        #expect(h.keys.startCount == 2)
        #expect(h.controller.keyStatus == .running)
    }

    @Test("권한이 있는 채 탭을 만들지 못한 상태도 다시 켜기로 켠다")
    func tapCreationFailed() async {
        let h = Harness(slider: 1.0)
        h.keys.startResult = .tapCreationFailed
        await h.start()
        #expect(h.controller.keyStatus == .tapCreationFailed)
        h.keys.startResult = .running
        h.controller.restartKeyInput()
        #expect(h.controller.keyStatus == .running)
    }

    @Test("메뉴를 열면 슬라이더를 다시 읽는다")
    func menuOpenReadsSlider() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.slider.value = 0.75  // 메뉴가 닫힌 동안 Control Center로 바꿨다
        h.controller.menuOpened()
        #expect(h.controller.position == 0.75)
    }

    @Test("부스트 중 메뉴를 열어도 슬라이더가 1.0이면 부스트를 끄지 않는다")
    func menuOpenWhileBoosting() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.menuOpened()
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
    }

    @Test("부스트 중 메뉴를 열었는데 슬라이더가 내려가 있으면 부스트가 끝난다")
    func menuOpenWhileBoostingBelowTop() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.slider.value = 0.5
        h.controller.menuOpened()
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.engine.count(.reset) == 1)
    }
}

/// Issue 테스트 11. 미리 데우기: 1.0에 닿을 때 probe가 불린다 (Q6)
@Suite("미리 데우기")
@MainActor
struct WarmUpTests {
    @Test("삼킨 키의 다음 위치가 1.0에 닿으면 probe한다. 그 전 칸에서는 하지 않는다")
    func keyReachingTop() async {
        let early = Harness(slider: 0.875)
        await early.start()
        early.advance(.seconds(2))
        #expect(early.press(.up) == .swallow)  // 15/16
        early.flush()
        #expect(early.engine.count(.probe) == 1)  // 시작 때 한 번뿐

        let h = Harness(slider: 0.9375)
        await h.start()
        h.advance(.seconds(2))
        #expect(h.press(.up) == .swallow)  // 1.0에 닿는다
        // 처리 함수 안에서는 부르지 않는다
        #expect(h.engine.count(.probe) == 1)
        h.flush()
        await h.settle()
        #expect(h.engine.count(.probe) == 2)
    }

    @Test("메뉴 슬라이더가 1.0에 닿을 때 probe한다")
    func menuReachingTop() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.advance(.seconds(2))
        h.controller.menuSliderMoved(to: 0.9)
        await h.settle()
        #expect(h.engine.count(.probe) == 1)
        h.controller.menuSliderMoved(to: 1.2)
        await h.settle()
        #expect(h.engine.count(.probe) == 2)
    }

    @Test("메뉴를 열 때 probe하고, 자동 밝기도 다시 읽는다")
    func menuOpen() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.advance(.seconds(2))
        h.controller.menuOpened()
        await h.settle()
        #expect(h.engine.count(.probe) == 2)
        #expect(h.status.readCount == 2)
    }

    @Test("짧은 간격 안에는 다시 부르지 않는다")
    func throttled() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.menuOpened()
        h.controller.menuOpened()
        await h.settle()
        #expect(h.engine.count(.probe) == 1)
        h.advance(.milliseconds(1100))
        h.controller.menuOpened()
        await h.settle()
        #expect(h.engine.count(.probe) == 2)
    }

    @Test("이미 돌고 있으면 또 부르지 않는다")
    func notWhileRunning() async {
        let h = Harness(slider: 0.5)
        h.engine.holdsProbe = true
        h.controller.start()
        await Task.yield()
        h.advance(.seconds(2))
        h.controller.menuOpened()
        h.controller.menuOpened()
        #expect(h.engine.count(.probe) == 1)
        h.engine.releaseProbe()
        await h.settle()
        #expect(h.controller.engineStatus == .ready)
    }

    @Test("부스트 중에는 데우지 않는다")
    func notWhileBoosting() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.advance(.seconds(2))
        h.controller.menuOpened()
        await h.settle()
        #expect(h.engine.count(.probe) == 1)
    }

    @Test("엔진 probe 결과에 없는 자동 밝기를 따로 읽어 바뀌었으면 알린다")
    func autoBrightnessChange() async {
        let h = Harness(slider: 1.0, autoBrightness: false)
        await h.start()
        #expect(!h.controller.autoBrightnessOn)
        h.status.setAutoBrightness(true)
        h.advance(.seconds(2))
        h.controller.menuOpened()
        await h.settle()
        #expect(h.controller.autoBrightnessOn)
        #expect(h.press(.up) == .swallow)  // 이제 막힌다. 앱이 받고 알림을 보인다
        h.flush()
        #expect(h.controller.latestNotice == .brightness(.autoBrightnessOn))

        h.status.setAutoBrightness(false)
        h.advance(.seconds(2))
        h.controller.menuOpened()
        await h.settle()
        #expect(!h.controller.autoBrightnessOn)
    }

    @Test("자동 밝기를 읽지 못해도 계속 동작한다")
    func autoBrightnessReadFails() async {
        let h = Harness(slider: 1.0)
        h.status.result = .failure(.toolFailed("가짜"))
        await h.start()
        #expect(h.controller.engineStatus == .ready)
        #expect(!h.controller.autoBrightnessOn)
    }

    @Test("probe가 사용 불가에서 사용 가능으로 바뀌면 준비됨이 된다")
    func becomesAvailable() async {
        let h = Harness(slider: 1.0, availability: .unavailable(.capUnreadable))
        await h.start()
        #expect(h.controller.engineStatus == .unavailable(.capUnreadable))
        h.engine.availability = .available
        h.advance(.seconds(2))
        h.controller.menuOpened()
        await h.settle()
        #expect(h.controller.engineStatus == .ready)
        #expect(h.controller.engineAvailable)
    }

    @Test("probe가 사용 가능에서 사용 불가로 바뀌면 이유가 보인다")
    func becomesUnavailable() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.engine.availability = .unavailable(.noBuiltInDisplay)
        h.advance(.seconds(2))
        h.controller.menuOpened()
        await h.settle()
        #expect(h.controller.engineStatus == .unavailable(.noBuiltInDisplay))
    }
}
