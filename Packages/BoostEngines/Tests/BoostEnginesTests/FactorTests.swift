import Testing
@testable import BoostEngines

/// 테스트 2. nit → 배율 k (k = targetNits ÷ 500)
@Suite("nit → 배율")
@MainActor
struct FactorTests {
    @Test("750 → 1.5, 1000 → 2.0으로 띄운다")
    func factors() async throws {
        let (engine, system) = await makeProbedEngine()
        try engine.apply(targetNits: 750)
        #expect(system.displayed?.factor == 1.5)
        try engine.apply(targetNits: 1000)
        #expect(system.displayed?.factor == 2.0)
    }

    @Test("500 → 1.0은 오류가 아니고 끈다(reset과 같은 상태)")
    func fiveHundredTurnsOff() async throws {
        let (engine, system) = await makeProbedEngine()
        try engine.apply(targetNits: 750)
        #expect(system.displayed != nil)

        try engine.apply(targetNits: 500)
        #expect(isOff(engine, system))
        #expect(OverlayEngine.factor(forTargetNits: 500) == 1.0)
    }

    @Test("받는 범위 안의 모든 값에서 k × 500 ≤ 1000이고 1.0 ≤ k ≤ 2.0이다")
    func neverExceedsCap() {
        var values: [Double] = [500, 500.0.nextUp, 999.999, 1000.0.nextDown, 1000]
        values += (0...5000).map { 500 + Double($0) / 10 }
        for nits in values {
            guard let factor = OverlayEngine.factor(forTargetNits: nits) else {
                Issue.record("\(nits)nit를 거부했다")
                continue
            }
            #expect(factor * 500 <= 1000, "\(nits)nit")
            #expect(factor >= 1.0 && factor <= 2.0, "\(nits)nit")
        }
    }

    @Test("그리는 값: 배율 내용은 화소 k, headroom만 요청은 화소 1.0. headroom 요청은 설정을 따른다")
    func frameValues() {
        let match = OverlayConfiguration(headroom: .match)
        let unset = OverlayConfiguration(headroom: .unset)
        let over = OverlayConfiguration(compositing: .over)

        let factorFrame = OverlayFrame(factor: 1.5, content: .factor, configuration: match)
        #expect(factorFrame.pixelValue == 1.5)
        #expect(factorFrame.contentsHeadroom == 1.5)
        #expect(factorFrame.alpha == 1.0)

        let headroomFrame = OverlayFrame(factor: 1.5, content: .headroomOnly, configuration: match)
        #expect(headroomFrame.pixelValue == 1.0)
        #expect(headroomFrame.contentsHeadroom == 1.5)

        #expect(OverlayFrame(factor: 1.5, content: .factor, configuration: unset).contentsHeadroom == nil)
        #expect(OverlayFrame(factor: 1.5, content: .factor, configuration: over).alpha == 0.5)
    }
}
