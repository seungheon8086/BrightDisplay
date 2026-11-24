import Foundation
import Testing
@testable import BoostEngines
@testable import overlay_lab

/// 다시 그리기 옵션 테스트 (#26). 화면을 바꾸지 않는다.
@Suite("--redraw 해석")
struct RedrawOptionTests {
    private func redraw(_ arguments: [String]) -> OverlayConfiguration.Redraw? {
        guard case .success(.run(let options)) = LabInvocation.parse(arguments) else { return nil }
        return options.configuration.redraw
    }

    @Test("기본값은 once")
    func defaultValue() {
        #expect(redraw([]) == .once)
        #expect(OverlayConfiguration().redraw == .once)
    }

    @Test("세 값을 읽는다", arguments: ["once", "continuous", "burst"])
    func accepts(value: String) {
        #expect(redraw(["--redraw", value])?.rawValue == value)
    }

    @Test("원시값은 시작 인자 값이다")
    func rawValues() {
        #expect(OverlayConfiguration.Redraw.allCases.map(\.rawValue) == ["once", "continuous", "burst"])
    }

    @Test("틀린 값, 값 빠짐, 두 번 준 인자는 거부한다")
    func rejects() {
        for arguments in [["--redraw", "always"], ["--redraw", "Burst"], ["--redraw"],
                          ["--redraw", "once", "--redraw", "burst"]] {
            guard case .failure = LabInvocation.parse(arguments) else {
                Issue.record("거부해야 한다: \(arguments)")
                continue
            }
        }
    }
}

@Suite("burst 일정")
struct RedrawScheduleTests {
    @Test("burst: 0.5초 미만은 화면 갱신마다(0), 0.5초부터는 4Hz(0.25초)",
          arguments: [(0.0, 0.0), (0.25, 0.0), (0.4999, 0.0), (0.5, 0.25), (1.0, 0.25), (60.0, 0.25)])
    func burst(elapsed: Double, expected: Double) {
        #expect(RedrawSchedule.interval(redraw: .burst, elapsed: elapsed) == expected)
    }

    @Test("음수 경과 시간은 값을 막 바꾼 것으로 본다")
    func negativeElapsed() {
        #expect(RedrawSchedule.interval(redraw: .burst, elapsed: -1) == 0)
    }

    @Test("continuous는 늘 화면 갱신마다, once는 다시 그리지 않는다")
    func otherModes() {
        #expect(RedrawSchedule.interval(redraw: .continuous, elapsed: 100) == 0)
        #expect(RedrawSchedule.interval(redraw: .once, elapsed: 0) == nil)
    }
}

/// 가짜 시계: 테스트가 시각을 직접 정한다.
@MainActor
private final class Clock {
    var now: TimeInterval = 1000
}

@Suite("엔진 다시 그리기")
@MainActor
struct EngineRedrawTests {
    private func make(_ redraw: OverlayConfiguration.Redraw) async -> (OverlayEngine, FakeOverlaySystem, Clock) {
        let system = FakeOverlaySystem()
        let clock = Clock()
        let engine = OverlayEngine(
            configuration: OverlayConfiguration(redraw: redraw), system: system, clock: { clock.now })
        _ = await engine.probe()
        return (engine, system, clock)
    }

    @Test("once: 화면 갱신 신호를 받지 않고, 처음 한 번만 그린다")
    func once() async throws {
        let (engine, system, clock) = await make(.once)
        try engine.apply(targetNits: 625)
        clock.now += 1
        system.simulateRefresh()
        #expect(system.onRefresh == nil)
        #expect(system.redrawCount == 0)
        #expect(engine.framesDrawn == 1)
    }

    @Test("continuous: 신호마다 다시 그린다")
    func continuous() async throws {
        let (engine, system, clock) = await make(.continuous)
        try engine.apply(targetNits: 625)
        for _ in 0..<5 {
            clock.now += 1.0 / 120
            system.simulateRefresh()
        }
        #expect(system.redrawCount == 5)
        #expect(engine.framesDrawn == 6)  // 처음 그리기 포함
    }

    @Test("burst: 0.5초는 신호마다, 그 뒤에는 0.25초에 한 번")
    func burst() async throws {
        let (engine, system, clock) = await make(.burst)
        try engine.apply(targetNits: 625)
        // 0.5초 미만: 0.125초 간격 신호 3번(0.125, 0.25, 0.375) 모두 그린다.
        for _ in 0..<3 { clock.now += 0.125; system.simulateRefresh() }
        #expect(system.redrawCount == 3)
        // 0.5초(그린 마지막 시각 0.375 + 0.125): 쉬는 구간이라 0.25초가 안 지났으면 안 그린다.
        clock.now += 0.125; system.simulateRefresh()
        #expect(system.redrawCount == 3)
        // 0.625초: 마지막 그림(0.375)에서 0.25초 → 그린다.
        clock.now += 0.125; system.simulateRefresh()
        #expect(system.redrawCount == 4)
        // 값을 바꾸면 다시 0.5초 동안 신호마다 그린다.
        try engine.apply(targetNits: 800)
        clock.now += 0.1; system.simulateRefresh()
        clock.now += 0.1; system.simulateRefresh()
        #expect(system.redrawCount == 6)
    }

    @Test("reset 뒤 그린 횟수는 0이고 다시 그리기가 멈춘다")
    func resetStops() async throws {
        let (engine, system, clock) = await make(.continuous)
        try engine.apply(targetNits: 625)
        clock.now += 0.01; system.simulateRefresh()
        #expect(engine.framesDrawn == 2)

        engine.reset()
        #expect(engine.framesDrawn == 0)
        #expect(engine.framesSkipped == 0)
        let before = system.redrawCount
        clock.now += 0.01; system.simulateRefresh()
        #expect(system.redrawCount == before)
        #expect(engine.framesDrawn == 0)
    }

    @Test("그리지 못한 프레임은 건너뛰고 세며, 끄지 않는다")
    func skipped() async throws {
        let (engine, system, clock) = await make(.continuous)
        try engine.apply(targetNits: 625)
        system.redrawSucceeds = false
        clock.now += 0.01; system.simulateRefresh()
        clock.now += 0.01; system.simulateRefresh()
        #expect(engine.framesSkipped == 2)
        #expect(engine.framesDrawn == 1)
        #expect(engine.shownFrame != nil)
        system.redrawSucceeds = true
        clock.now += 0.01; system.simulateRefresh()
        #expect(engine.framesDrawn == 2)
    }

    @Test("처음 그리기(apply) 실패는 던지고 꺼진다")
    func applyFailureStillThrows() async {
        let (engine, system, _) = await make(.continuous)
        system.showError = .systemFailure(reason: "가짜")
        #expect(applyError(engine, 625) != nil)
        #expect(isOff(engine, system))
        #expect(engine.framesDrawn == 0)
    }
}
