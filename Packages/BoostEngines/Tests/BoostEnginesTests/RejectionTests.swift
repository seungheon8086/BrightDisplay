import Testing
@testable import BoostEngines

/// 테스트 4. 거부한 뒤 상태는 꺼짐이다 (P5).
@Suite("거부 뒤 꺼짐")
@MainActor
struct RejectionTests {
    @Test(
        "켜진 상태에서 범위 밖 값을 받으면 끄고 던진다",
        arguments: [Double(1000).nextUp, Double(500).nextDown, 0.0, -1.0, .nan, .infinity, -.infinity]
    )
    func outOfRangeTurnsOff(targetNits: Double) async throws {
        let (engine, system) = await makeProbedEngine()
        try engine.apply(targetNits: 750)
        #expect(system.displayed != nil)

        #expect(applyError(engine, targetNits) != nil)
        #expect(isOff(engine, system))
    }

    @Test("probe가 available을 돌려준 적이 없으면 unavailable로 거부하고 꺼진 상태다")
    func requiresProbe() async {
        let system = FakeOverlaySystem()
        let engine = OverlayEngine(configuration: OverlayConfiguration(), system: system)
        guard case .unavailable? = applyError(engine, 750) else {
            Issue.record("unavailable이 아니다")
            return
        }
        #expect(isOff(engine, system))
        #expect(system.showCount == 0)
    }

    @Test("내장 디스플레이가 없어 probe가 unavailable이면 apply도 거부한다")
    func probeUnavailable() async {
        let system = FakeOverlaySystem()
        system.screen = nil
        let engine = OverlayEngine(configuration: OverlayConfiguration(), system: system)
        guard case .unavailable = await engine.probe() else {
            Issue.record("probe가 unavailable이 아니다")
            return
        }
        guard case .unavailable? = applyError(engine, 750) else {
            Issue.record("apply가 unavailable이 아니다")
            return
        }
        #expect(isOff(engine, system))
    }

    @Test("범위 검사가 probe 검사보다 먼저다")
    func rangeBeforeProbe() {
        let engine = OverlayEngine(configuration: OverlayConfiguration(), system: FakeOverlaySystem())
        #expect(applyError(engine, 2000) == .targetOutOfRange(2000))
    }

    @Test(
        "시스템이 실패하면 그 오류를 그대로 던지고 꺼진 상태다",
        arguments: [
            BoostEngineError.systemFailure(reason: "가짜 Metal 실패"),
            BoostEngineError.unavailable(reason: "가짜 내장 디스플레이 없음"),
        ]
    )
    func systemFailureTurnsOff(error: BoostEngineError) async throws {
        let (engine, system) = await makeProbedEngine()
        try engine.apply(targetNits: 750)

        system.showError = error
        #expect(applyError(engine, 900) == error)
        #expect(isOff(engine, system))
    }
}
