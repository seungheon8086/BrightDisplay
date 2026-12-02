import BrightnessCore
import SystemBridge
import Testing
@testable import AppIntegration

/// Issue 테스트 6·7. P5: 긴급 해제·종료에서 reset, 종료는 엔진 예약이 끝날 때까지 기다린다. 잠자기·잠금이 겹쳐도 한 번씩.
@Suite("안전한 실패 (P5)")
@MainActor
struct SafetyTests {
    @Test("긴급 해제는 부스트를 끄고 알린다")
    func emergencyInBoost() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.emergencyRelease()
        #expect(h.engine.count(.reset) == 1)
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.controller.latestNotice == .brightness(.emergencyReleased))
    }

    @Test("긴급 해제는 일반 상태에서도 엔진을 reset한다")
    func emergencyInNormal() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.emergencyRelease()
        #expect(h.engine.count(.reset) == 1)
        #expect(h.controller.state == .normal(position: 0.5))
    }

    @Test("일시 정지 중 긴급 해제도 reset하고 1.0으로 둔다")
    func emergencyWhilePaused() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.willSleep)
        #expect(h.engine.count(.suspend) == 1)  // 잠자기는 프리셋을 두는 끄기다(G2). 긴급 해제는 늘 reset이다.
        h.controller.emergencyRelease()
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.engine.count(.reset) == 1)
    }

    @Test("엔진이 probe되기 전이거나 사용 불가여도 긴급 해제는 reset을 부른다")
    func emergencyWithoutEngine() async {
        let h = Harness(slider: 1.0, availability: .unavailable(.noBuiltInDisplay))
        await h.start()
        h.controller.emergencyRelease()
        #expect(h.engine.count(.reset) == 1)
    }

    // MARK: 종료

    @Test("종료: reset하고, 키 탭을 내리고, 정리를 부르고, 엔진 예약이 0이 될 때까지 기다린 뒤 끝낸다")
    func shutDownWaitsForEngineWork() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.engine.pendingWorkCount = 2  // 되돌리기 흔들기가 돌고 있다
        var completed = 0
        var cleaned = 0
        h.controller.shutDown(cleanup: { cleaned += 1 }, completion: { completed += 1 })

        #expect(h.engine.count(.reset) == 1)
        #expect(h.keys.stopCount == 1)
        #expect(cleaned == 1)
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(completed == 0)

        h.advance(.milliseconds(500))
        #expect(completed == 0)
        h.engine.pendingWorkCount = 1
        h.advance(.milliseconds(500))
        #expect(completed == 0)
        h.engine.pendingWorkCount = 0
        h.advance(.milliseconds(50))
        #expect(completed == 1)
        h.advance(.seconds(5))
        #expect(completed == 1)  // 한 번만
    }

    @Test("예약이 끝나지 않아도 3초가 지나면 끝낸다")
    func shutDownTimesOut() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.engine.pendingWorkCount = 1
        var completed = 0
        h.controller.shutDown { completed += 1 }
        h.advance(.milliseconds(2900))
        #expect(completed == 0)
        h.advance(.milliseconds(200))
        #expect(completed == 1)
    }

    @Test("엔진이 예약을 하지 않았으면 바로 끝낸다")
    func shutDownImmediately() async {
        let h = Harness(slider: 1.0)
        await h.start()
        var completed = 0
        h.controller.shutDown { completed += 1 }
        #expect(completed == 1)
        #expect(h.engine.count(.reset) == 1)  // 일반 상태에서도 willTerminate는 reset을 낸다
    }

    @Test("종료는 기다리는 apply를 취소한다")
    func shutDownCancelsPendingApply() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.menuSliderMoved(to: 1.5)
        #expect(h.controller.runner.hasPendingApply)
        h.controller.shutDown {}
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(!h.controller.runner.hasPendingApply)
    }

    @Test("종료 중에는 새 사건을 받지 않는다. 메뉴로 다시 부스트할 수 없다")
    func shutDownIgnoresNewEvents() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.engine.pendingWorkCount = 1
        h.controller.shutDown {}
        h.controller.menuSliderMoved(to: 1.5)
        h.controller.handle(.willSleep)
        h.controller.menuOpened()
        h.advance(.seconds(1))
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: 1.0))
    }

    @Test("종료를 두 번 요청하면 같은 대기가 끝날 때 둘 다 부른다. reset은 한 번이다")
    func shutDownTwice() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.engine.pendingWorkCount = 1
        var completed = 0
        h.controller.shutDown { completed += 1 }
        h.controller.shutDown { completed += 1 }
        #expect(h.engine.count(.reset) == 1)
        h.engine.pendingWorkCount = 0
        h.advance(.milliseconds(50))
        #expect(completed == 2)
    }

    @Test("갈아탄 옛 엔진의 예약도 기다린다")
    func shutDownWaitsForRetiredEngine() async {
        let h = Harness(slider: 1.0)
        await h.start()
        let old = h.engine
        h.controller.setNativeMaxNits(700)
        await h.settle()
        old.pendingWorkCount = 1  // 옛 엔진의 되돌리기 흔들기가 아직 돈다
        var completed = 0
        h.controller.shutDown { completed += 1 }
        h.advance(.milliseconds(500))
        #expect(completed == 0)
        old.pendingWorkCount = 0
        h.advance(.milliseconds(50))
        #expect(completed == 1)
    }

    // MARK: 잠자기·잠금

    @Test("잠자기·화면 꺼짐·잠금이 겹쳐도 willSleep은 한 번, didWake는 모두 풀렸을 때 한 번이다")
    func overlappingSleepReasons() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        #expect(h.engine.applied.count == 1)

        h.controller.handle(.screensDidSleep)
        #expect(h.controller.state == .paused(resumePosition: 1.5))
        #expect(h.engine.count(.suspend) == 1)
        h.controller.handle(.screenLocked)
        h.controller.handle(.willSleep)
        #expect(h.engine.count(.suspend) == 1)  // 또 부르지 않았다

        h.controller.handle(.didWake)
        h.controller.handle(.screensDidWake)
        #expect(h.controller.wakeTask == nil)
        #expect(h.engine.applied.count == 1)  // 아직 잠금이 남았다
        #expect(h.controller.state == .paused(resumePosition: 1.5))

        h.controller.handle(.screenUnlocked)
        await h.controller.wakeTask?.value
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
        #expect(h.engine.applied.count == 2)
        #expect(h.engine.applied.last == h.nits(at: 1.5))
        #expect(h.engine.count(.suspend) == 1)
        #expect(h.engine.count(.reset) == 0)  // 깨어나 부스트를 다시 켰으니 프리셋을 되돌리지 않는다
    }

    @Test("깨어날 때 먼저 probe한다")
    func probesBeforeWake() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        let probes = h.engine.count(.probe)
        h.advance(.milliseconds(1))  // 간격 거르기와 상관없이 부른다
        h.controller.handle(.willSleep)
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.engine.count(.probe) == probes + 1)
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
    }

    @Test("probe를 기다리는 동안 다시 잠들면 깨우지 않는다")
    func sleepsAgainWhileProbing() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.willSleep)
        h.engine.holdsProbe = true
        h.controller.handle(.didWake)
        await Task.yield()
        h.controller.handle(.screensDidSleep)  // 다시 잠들었다
        h.engine.releaseProbe()
        await h.controller.wakeTask?.value
        #expect(h.controller.state == .paused(resumePosition: 1.5))
        #expect(h.engine.applied.count == 1)
    }

    @Test("부스트 중이 아니면 깨어나도 아무 일도 없다. 슬라이더를 내렸다면 그 값으로 간다")
    func wakeWhileNormal() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.handle(.willSleep)
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.engine.applied.isEmpty)
    }

    @Test("50%에서 부스트한 뒤 잠자고 깨어나면 부스트로 돌아온다 (상태 머신이 쓴 슬라이더 값을 안다)")
    func wakeAfterBoostFromBelow() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.willSleep)
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
    }

    @Test("슬라이더 쓰기가 실패하면 1초 뒤 일반으로 돌아가고 apply는 부르지 않는다 (#58)")
    func sliderWriteFailureEndsAsNormal() async {
        let h = Harness(slider: 0.5, sliderSetFails: true)
        await h.start()
        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.milliseconds(1500))
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.engine.applied.isEmpty)
        #expect(h.engine.count(.reset) >= 1)
    }

    @Test("슬라이더 쓰기 실패 뒤 1초 전에 잠자고 깨면, 깰 때 읽은 슬라이더로 바로 일반이 된다 (#58, #82)")
    func sliderWriteFailureThenSleepWake() async {
        let h = Harness(slider: 0.5, sliderSetFails: true)
        await h.start()
        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.milliseconds(200))
        h.controller.handle(.willSleep)
        let applies = h.engine.applied.count
        let resetsBeforeWake = h.engine.count(.reset)
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.engine.applied.count == applies)
        #expect(h.engine.count(.reset) == resetsBeforeWake + 1)  // 깨어나 부스트를 되살리지 않으면 reset으로 프리셋을 되돌린다(G3)
    }

    // MARK: 깨어날 때 슬라이더를 다시 읽어 넣는다 (#82)

    /// 부스트 1.5까지 가서 `apply`가 한 번 불린 상태로 잠들게 한다.
    private func boostedAndAsleep(_ h: Harness) async {
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.willSleep)
    }

    @Test("부스트 중 잠든 사이 슬라이더를 내렸다면, 깨어날 때 읽은 값의 일반이 된다. apply·OSD는 없고 reset으로 프리셋을 되돌린다 (#82, G3)")
    func wakeRereadsLoweredSlider() async {
        let h = Harness(slider: 1.0)
        await boostedAndAsleep(h)
        let applies = h.engine.applied.count
        let resets = h.engine.count(.reset)
        let shown = h.osd.shown.count
        h.slider.value = 0.6
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        h.advance(.milliseconds(300))
        #expect(h.controller.state == .normal(position: Double(Float(0.6))))
        #expect(h.engine.applied.count == applies)
        #expect(h.engine.count(.reset) == resets + 1)  // 잠들 때 프리셋을 두었으므로, 깨어나 일반이 되면 reset으로 되돌린다(G3)
        #expect(h.osd.shown.count == shown)
    }

    @Test("슬라이더가 그대로 맨 위면 깨어날 때 부스트로 돌아오고 apply를 한 번 더 한다 (#82)")
    func wakeKeepsBoostWhenSliderAtTop() async {
        let h = Harness(slider: 1.0)
        await boostedAndAsleep(h)
        let applies = h.engine.applied.count
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        h.advance(.milliseconds(300))
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
        #expect(h.engine.applied.count == applies + 1)
    }

    @Test("슬라이더가 1.0 바로 아래(0.99999994)여도 맨 위로 보고 부스트로 돌아온다 (#82)")
    func wakeSnapsNearTopToTop() async {
        let h = Harness(slider: 1.0)
        await boostedAndAsleep(h)
        h.slider.value = Float(1).nextDown
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
    }

    @Test("슬라이더가 기준(0.992) 바로 아래(0.99)면 그 값의 일반이 된다 (#82)")
    func wakeBelowThresholdGoesNormal() async {
        let h = Harness(slider: 1.0)
        await boostedAndAsleep(h)
        h.slider.value = 0.99
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.controller.state == .normal(position: Double(Float(0.99))))
    }

    @Test("깨어날 때 슬라이더를 읽지 못하면 넣지 않고 부스트로 돌아온다 (#82)")
    func wakeSliderReadFailureKeepsBoost() async {
        let h = Harness(slider: 1.0)
        await boostedAndAsleep(h)
        let applies = h.engine.applied.count
        h.slider.value = 0.6
        h.slider.getFails = true
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        h.advance(.milliseconds(300))
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
        #expect(h.engine.applied.count == applies + 1)
    }

    @Test("엔진이 슬라이더를 흔드는 중(예약 남음)이면 읽지 않고 부스트로 돌아온다 (#82)")
    func wakeSkipsReadWhileEngineBusy() async {
        let h = Harness(slider: 1.0)
        await boostedAndAsleep(h)
        h.engine.pendingWorkCount = 1
        h.slider.value = 0.984375
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
    }

    @Test("일반 상태로 잠들었다 깨면 읽지 않는다. 상태 그대로, apply 없음 (#82)")
    func wakeWhileNormalDoesNotRead() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.handle(.willSleep)
        h.slider.value = 0.7
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.engine.applied.isEmpty)
    }

    @Test("종료가 시작되면 잠자기 알림을 무시한다")
    func sleepAfterShutdown() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.engine.pendingWorkCount = 1
        h.controller.shutDown {}
        h.controller.handle(.willSleep)
        #expect(h.controller.state == .normal(position: 1.0))
    }
}
