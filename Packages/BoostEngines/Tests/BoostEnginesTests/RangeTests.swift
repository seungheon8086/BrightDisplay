import Testing
@testable import BoostEngines

/// 테스트 1. 범위 검사: 500 ≤ targetNits ≤ 1000만 받는다.
@Suite("범위 검사")
@MainActor
struct RangeTests {
    @Test("끝값 500과 1000은 받는다", arguments: [500.0, 1000.0])
    func acceptsBounds(targetNits: Double) async {
        let (engine, _) = await makeProbedEngine()
        #expect(applyError(engine, targetNits) == nil)
    }

    @Test(
        "범위 밖 값은 targetOutOfRange(받은 값)으로 거부한다",
        arguments: [
            Double(1000).nextUp, Double(500).nextDown, 0.0, -0.0, -1.0, -500.0, 1500.0,
            .infinity, -.infinity, .greatestFiniteMagnitude, -.greatestFiniteMagnitude,
        ]
    )
    func rejectsOutOfRange(targetNits: Double) async {
        let (engine, _) = await makeProbedEngine()
        #expect(applyError(engine, targetNits) == .targetOutOfRange(targetNits))
    }

    @Test("NaN은 targetOutOfRange(NaN)으로 거부한다")
    func rejectsNaN() async {
        let (engine, _) = await makeProbedEngine()
        // NaN은 자기 자신과도 같지 않아서 == 대신 담긴 값을 꺼내 본다.
        guard case .targetOutOfRange(let value)? = applyError(engine, .nan) else {
            Issue.record("targetOutOfRange가 아니다")
            return
        }
        #expect(value.isNaN)
    }

    @Test("apply(targetNits:content:)도 같은 범위를 쓴다(headroom만 요청: h 1.0–2.0)")
    func headroomOnlyUsesSameRange() async {
        let (engine, system) = await makeProbedEngine()
        #expect(throws: BoostEngineError.targetOutOfRange(1000.0.nextUp)) {
            try engine.apply(targetNits: 1000.0.nextUp, content: .headroomOnly)
        }
        #expect(throws: BoostEngineError.targetOutOfRange(500.0.nextDown)) {
            try engine.apply(targetNits: 500.0.nextDown, content: .headroomOnly)
        }
        try? engine.apply(targetNits: 1000, content: .headroomOnly)
        #expect(system.displayed?.factor == 2.0)
        #expect(system.displayed?.pixelValue == 1.0)
    }
}
