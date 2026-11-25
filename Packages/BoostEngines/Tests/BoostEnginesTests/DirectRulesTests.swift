import SystemBridge
import BoostEngines
import Foundation
import Testing

/// 테스트 1, 2, 4, 5 (#34): 값 범위, 단계 규칙, 16.16 변환, 쓸 수 있는 키
@Suite("direct-lab 쓰기 규칙")
struct DirectRulesTests {
    private func context(_ stage: LabStage, level: Double = 600, cap: Double = 600, currentCap: Double = 600, limit: Double = 1000) -> WriteContext {
        WriteContext(stage: stage, originalLevel: level, originalCap: cap, currentCap: currentCap, displayBrightnessCap: limit)
    }

    private func rejection(_ key: FramebufferKey, _ nits: Double, _ context: WriteContext) -> WriteRejection? {
        do {
            try DirectWriteRules.validate(key: key, nits: nits, in: context)
            return nil
        } catch {
            return error
        }
    }

    @Test("값 범위: 399.9와 1000.1은 거부, 400과 1000은 받는다")
    func range() {
        // 원래 값을 넓게 잡아 ±25%에 걸리지 않게 한다(원래 500: 375–625, 원래 800: 600–1000).
        #expect(rejection(.level, 399.9, context(.two, level: 450)) == .outOfRange(nits: 399.9))
        #expect(rejection(.level, 400, context(.two, level: 450)) == nil)
        #expect(rejection(.level, 1000.1, context(.two, level: 900)) == .outOfRange(nits: 1000.1))
        #expect(rejection(.level, 1000, context(.two, level: 900)) == nil)
    }

    @Test("NaN과 ∞는 거부", arguments: [Double.nan, .infinity, -.infinity])
    func notFinite(_ nits: Double) {
        #expect(rejection(.level, nits, context(.two)) == .notFinite)
    }

    @Test("원래 값의 ±25%: 경계는 받고 넘으면 거부")
    func relativeStep() {
        let two = context(.two, level: 600)  // 450–750
        #expect(rejection(.level, 450, two) == nil)
        #expect(rejection(.level, 750, two) == nil)
        #expect(rejection(.level, 449.9, two) == .stepTooLarge(.level, nits: 449.9, original: 600))
        #expect(rejection(.level, 750.1, two) == .stepTooLarge(.level, nits: 750.1, original: 600))
    }

    @Test("상한도 원래 상한의 ±25%이고, 상한 > DisplayBrightnessCap은 거부")
    func capRules() {
        let three = context(.three, cap: 600, limit: 700)
        #expect(rejection(.cap, 700, three) == nil)
        #expect(rejection(.cap, 700.1, three) == .capAboveDisplayBrightnessCap(nits: 700.1, limit: 700))
        #expect(rejection(.cap, 449.9, three) == .stepTooLarge(.cap, nits: 449.9, original: 600))
    }

    @Test("단계 ①: 원래 값 이상의 level과 cap은 거부")
    func stageOne() {
        let one = context(.one)
        #expect(rejection(.level, 580, one) == nil)
        #expect(rejection(.level, 600, one) == .levelNotBelowOriginal(nits: 600, original: 600))
        #expect(rejection(.level, 620, one) == .levelNotBelowOriginal(nits: 620, original: 600))
        #expect(rejection(.cap, 580, one) == .keyNotAllowedInStage(.cap, .one))
    }

    @Test("단계 ②: level만. cap은 거부. 지금 상한보다 큰 level도 받는다(관찰용)")
    func stageTwo() {
        let two = context(.two)
        #expect(rejection(.level, 620, two) == nil)
        #expect(rejection(.cap, 620, two) == .keyNotAllowedInStage(.cap, .two))
    }

    @Test("단계 ③: cap과 level을 쓸 수 있고, level은 지금 상한 이하만")
    func stageThree() {
        let before = context(.three, currentCap: 600)
        #expect(rejection(.cap, 720, before) == nil)
        #expect(rejection(.level, 720, before) == .levelAboveCap(nits: 720, cap: 600))
        let after = context(.three, currentCap: 720)
        #expect(rejection(.level, 720, after) == nil)
        #expect(rejection(.level, 720.1, after) == .levelAboveCap(nits: 720.1, cap: 720))
    }

    @Test("16.16 변환 왕복", arguments: [600.0, 1600.0, 400.5, 601.0048828125])
    func roundTrip(_ nits: Double) throws {
        let raw = try #require(FixedPoint1616.raw(fromNits: nits))
        #expect(FixedPoint1616.nits(fromRaw: raw) == nits)
    }

    @Test("16.16 값: R3 원본 39387456은 601.0048828125nit(Issue의 601.0은 반올림 표기), 반올림은 .5를 0에서 먼 쪽으로")
    func fixedPointValues() {
        #expect(FixedPoint1616.nits(fromRaw: 39_387_456) == 601.0048828125)
        #expect(FixedPoint1616.raw(fromNits: 601.0048828125) == 39_387_456)
        #expect(FixedPoint1616.raw(fromNits: 601) == 39_387_136)
        #expect(FixedPoint1616.raw(fromNits: 600) == 39_321_600)
        #expect(FixedPoint1616.raw(fromNits: 1 + 0.5 / 65536) == 65_537)
        #expect(FixedPoint1616.raw(fromNits: .nan) == nil)
        #expect(FixedPoint1616.raw(fromNits: .infinity) == nil)
        #expect(FixedPoint1616.raw(fromNits: 1e30) == nil)
    }

    @Test("쓸 수 있는 키는 두 개뿐이다")
    func writableKeys() {
        #expect(FramebufferKey.allCases.map(\.rawValue) == ["IOMFBBrightnessLevel", "BLNitsCap"])
    }
}
