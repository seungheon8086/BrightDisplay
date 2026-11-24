import Testing
@testable import BoostEngines

/// 테스트 3. reset은 어떤 상태에서 불러도 안전하다 (P5).
@Suite("reset 안전")
@MainActor
struct ResetTests {
    @Test("처음 상태(probe 전)에서 불러도 된다")
    func fromFreshState() {
        let system = FakeOverlaySystem()
        let engine = OverlayEngine(configuration: OverlayConfiguration(), system: system)
        engine.reset()
        #expect(isOff(engine, system))
        #expect(system.hideCount == 1)
    }

    @Test("두 번 연속 불러도 된다(꺼진 뒤, 켜진 뒤)")
    func twiceInARow() async throws {
        let (engine, system) = await makeProbedEngine()
        engine.reset()
        engine.reset()
        #expect(isOff(engine, system))

        try engine.apply(targetNits: 800)
        engine.reset()
        engine.reset()
        #expect(isOff(engine, system))
    }

    @Test("범위 오류 뒤에 불러도 된다")
    func afterRangeError() async {
        let (engine, system) = await makeProbedEngine()
        #expect(applyError(engine, 2000) != nil)
        engine.reset()
        #expect(isOff(engine, system))
    }

    @Test("probe 전 오류 뒤에 불러도 된다")
    func afterUnavailableError() {
        let system = FakeOverlaySystem()
        let engine = OverlayEngine(configuration: OverlayConfiguration(), system: system)
        #expect(applyError(engine, 800) != nil)
        engine.reset()
        #expect(isOff(engine, system))
    }

    @Test("시스템 오류 뒤에 불러도 된다")
    func afterSystemError() async {
        let (engine, system) = await makeProbedEngine()
        system.showError = .systemFailure(reason: "가짜")
        #expect(applyError(engine, 800) != nil)
        engine.reset()
        #expect(isOff(engine, system))
    }
}
