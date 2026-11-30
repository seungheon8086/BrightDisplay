import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge
import Testing
@testable import AppIntegration

/// 보통 끄기 `releaseBoost`(#97, Q13): 키·메뉴로 부스트에서 100% 이하로 갈 때만 `engine.release()`, 비상 경로는 `reset()`
@Suite("보통 끄기 releaseBoost")
@MainActor
struct ReleaseBoostTests {
    /// 지금까지 엔진 `reset()`의 흔들기: 슬라이더를 1 − 1/64로 내려 둔다(0.5초 동안). 다음 키가 이 값을 읽는다.
    static func wiggle(_ h: Harness) -> @MainActor () -> Void {
        { [unowned h] in h.slider.value = 1 - 1.0 / 64 }
    }

    @Test("부스트에서 키로 100%: engine.release()를 부르고 reset()은 부르지 않는다. 미뤄 둔 apply도 없다")
    func keyCallsRelease() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.0625)
        #expect(h.press(.down) == .swallow)
        h.flush()
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.engine.count(.release) == 1)
        #expect(h.engine.count(.reset) == 0)
        #expect(!h.controller.runner.hasPendingApply)
    }

    @Test("부스트에서 내림 키 누르고 있기 7칸(131.25% → 14/16): 끝 위치 14/16 (한 칸 넘침 없음)")
    func holdDownSevenSteps() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.3125)
        // 엔진이 보통 끄기에서도 흔들었다면(지금까지) 슬라이더가 63/64로 내려가 다음 키가 15/16을 건너뛴다.
        h.engine.onReset = Self.wiggle(h)
        for _ in 0..<7 {
            _ = h.press(.down)
            h.flush()
            h.advance(.milliseconds(33))
        }
        #expect(h.controller.state == .normal(position: 0.875))
        #expect(h.slider.value == 0.875)
        #expect(h.engine.count(.release) == 1)
        #expect(h.engine.count(.reset) == 0)
    }

    @Test("대조: 보통 끄기에서 흔들면(예전 동작) 같은 7칸이 13/16에서 멈춘다")
    func oldWiggleOvershoots() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.3125)
        h.engine.onRelease = Self.wiggle(h)
        for _ in 0..<7 {
            _ = h.press(.down)
            h.flush()
            h.advance(.milliseconds(33))
        }
        #expect(h.controller.state == .normal(position: 0.8125))
    }

    @Test("긴급 해제·엔진 실패는 부스트 중이어도 reset()이다(release 아님)")
    func emergencyStillResets() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.emergencyRelease()
        #expect(h.engine.count(.reset) == 1)
        #expect(h.engine.count(.release) == 0)

        let failure = Harness(slider: 1.0)
        await failure.start()
        failure.boost(to: 1.5)
        failure.engineEvent(.turnedOff(.writeFailed("가짜")))
        failure.flush()
        #expect(failure.engine.count(.reset) >= 1)
        #expect(failure.engine.count(.release) == 0)
    }
}
