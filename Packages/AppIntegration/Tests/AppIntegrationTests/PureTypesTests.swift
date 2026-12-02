import BoostEngines
import CoreGraphics
import Foundation
import SystemBridge
import Testing
@testable import AppIntegration

@Suite("잠자기 이유 집합")
struct SleepReasonsTests {
    @Test("처음 걸릴 때만 willSleep, 마지막이 풀릴 때만 didWake다")
    func overlapping() {
        var reasons = SleepReasons()
        #expect(reasons.isEmpty)
        #expect(reasons.set(.screenSleep, active: true) == .becameAsleep)
        #expect(reasons.set(.screenLocked, active: true) == nil)
        #expect(reasons.set(.systemSleep, active: true) == nil)
        #expect(reasons.set(.systemSleep, active: false) == nil)
        #expect(reasons.set(.screenSleep, active: false) == nil)
        #expect(!reasons.isEmpty)
        #expect(reasons.set(.screenLocked, active: false) == .becameAwake)
        #expect(reasons.isEmpty)
    }

    @Test("같은 이유를 또 걸거나, 걸리지 않은 이유를 풀어도 아무 일도 없다")
    func idempotent() {
        var reasons = SleepReasons()
        #expect(reasons.set(.screenLocked, active: false) == nil)
        #expect(reasons.set(.screenLocked, active: true) == .becameAsleep)
        #expect(reasons.set(.screenLocked, active: true) == nil)
        #expect(reasons.set(.screenSleep, active: false) == nil)
        #expect(reasons.set(.screenLocked, active: false) == .becameAwake)
        #expect(reasons.set(.screenLocked, active: false) == nil)
    }

    @Test("깨어난 뒤 다시 잠들면 또 willSleep이다")
    func sleepAgain() {
        var reasons = SleepReasons()
        _ = reasons.set(.systemSleep, active: true)
        _ = reasons.set(.systemSleep, active: false)
        #expect(reasons.set(.systemSleep, active: true) == .becameAsleep)
    }
}

/// 엔진이 맡긴 예약을 세는 시스템 (Q12-2). 종료가 되돌리기 흔들기를 기다리는 근거다.
@Suite("예약 수 세기")
@MainActor
struct WorkCountingTests {
    @MainActor
    final class StubSystem: DirectSystem {
        let scheduler = FakeScheduler()
        let reader = FakeStatusReader()
        var coreBrightness: any CoreBrightnessStatusReading { reader }
        func modelIdentifier() -> String? { nil }
        func builtInDisplay() -> CGDirectDisplayID? { nil }
        func makeFramebuffer() throws(FramebufferError) -> any FramebufferAccess { throw .serviceNotFound }
        func makeSlider(display: CGDirectDisplayID) throws(SliderError) -> any SliderAccess { throw .frameworkUnavailable("스텁") }
        func makeSnapshotSource(framebuffer: any FramebufferAccess, slider: any SliderAccess) -> any SnapshotSource { StubSource() }
        func makePresetAccess(display: CGDirectDisplayID) throws(DisplayPresetError) -> any DisplayPresetAccess {
            throw .frameworkUnavailable("스텁")
        }
        func now() -> ContinuousClock.Instant { scheduler.now() }
        func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
            scheduler.schedule(after: delay, work)
        }
    }

    @MainActor
    final class StubSource: SnapshotSource {
        func start(mode: SnapshotMode, onSnapshot: @escaping @MainActor (DisplaySnapshot) -> Void) {}
        func stop() {}
    }

    @Test("예약하면 늘고, 불리면 줄고, 취소해도 줄고, 두 번 세지 않는다")
    func counts() {
        let base = StubSystem()
        let system = WorkCountingDirectSystem(base: base)
        var ran = 0
        let first = system.schedule(after: .milliseconds(100)) { ran += 1 }
        let second = system.schedule(after: .milliseconds(500)) { ran += 1 }
        #expect(system.pendingWorkCount == 2)

        base.scheduler.advance(.milliseconds(100))
        #expect(ran == 1)
        #expect(system.pendingWorkCount == 1)
        first.cancel()  // 이미 끝난 것을 취소해도 센 수가 바뀌지 않는다
        #expect(system.pendingWorkCount == 1)

        second.cancel()
        #expect(system.pendingWorkCount == 0)
        base.scheduler.advance(.seconds(1))
        #expect(ran == 1)  // 취소한 것은 불리지 않는다
    }

    @Test("엔진이 예약을 놓아도(참조를 버려도) 끝날 때까지 센다")
    func countsEvenIfEngineDropsHandle() {
        let base = StubSystem()
        let system = WorkCountingDirectSystem(base: base)
        var ran = false
        _ = system.schedule(after: .milliseconds(500)) { ran = true }  // 반환값을 놓는다
        #expect(system.pendingWorkCount == 1)
        base.scheduler.advance(.milliseconds(500))
        #expect(ran)
        #expect(system.pendingWorkCount == 0)
    }

    @Test("예약된 일이 새 예약을 하면 수가 0을 거치지 않는다(흔들기 단계가 이어진다)")
    func chainedWorkNeverReachesZero() {
        let base = StubSystem()
        let system = WorkCountingDirectSystem(base: base)
        var countsInside: [Int] = []
        _ = system.schedule(after: .milliseconds(500)) { [system] in
            _ = system.schedule(after: .milliseconds(500)) {}
            countsInside.append(system.pendingWorkCount)
        }
        base.scheduler.advance(.milliseconds(500))
        #expect(countsInside == [2])  // 옛 것이 끝나기 전에 새 것이 들어와 있다
        #expect(system.pendingWorkCount == 1)
        base.scheduler.advance(.milliseconds(500))
        #expect(system.pendingWorkCount == 0)
    }

    @Test("나머지 호출은 감싼 시스템으로 그대로 간다")
    func forwards() async {
        let base = StubSystem()
        let system = WorkCountingDirectSystem(base: base)
        #expect(system.modelIdentifier() == nil)
        #expect(system.builtInDisplay() == nil)
        #expect(system.now() == base.now())
        #expect(throws: FramebufferError.serviceNotFound) { try system.makeFramebuffer() }
    }

    @Test("DirectEngineDriver는 감싼 시스템을 통해 엔진을 만든다. probe 전에는 되돌리기를 하지 않는다")
    func driver() async {
        let base = StubSystem()
        let driver = DirectEngineDriver(configuration: DirectEngineConfiguration(nativeMaxNits: 500), base: base)
        #expect(driver.pendingWorkCount == 0)
        driver.restoreSystemValues()  // probe 전이라 아무것도 하지 않는다
        driver.reset()
        #expect(driver.pendingWorkCount == 0)
        let availability = await driver.probe()
        #expect(availability == .unavailable(.unsupportedModel("알 수 없음")))  // 스텁은 기종을 모른다
        var received = 0
        driver.onEvent = { _ in received += 1 }
        #expect(driver.onEvent != nil)
        _ = received
    }
}
