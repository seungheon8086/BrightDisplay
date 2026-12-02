import Testing
@testable import SystemBridge

/// D2 교차 확인에 쓰는 headroom: `min(Headroom, AvailableHeadroom)` (#104)
@Suite("유효 headroom 계산")
struct EffectiveHeadroomTests {
    private func effective(headroom: Double?, available: Double?) -> Double? {
        CoreBrightnessStatus(headroom: headroom, availableHeadroom: available).effectiveHeadroom
    }

    @Test("둘 다 있으면 작은 쪽: P3-500은 1.0, XDR은 1.2")
    func minOfBoth() {
        #expect(effective(headroom: 1.2, available: 1.0) == 1.0)
        #expect(effective(headroom: 1.2, available: 7.09) == 1.2)
        #expect(effective(headroom: 5, available: 1.0) == 1.0)   // P3-500에서 HDR이 보일 때
    }

    @Test("AvailableHeadroom이 없으면 Headroom 그대로(옛 규칙)")
    func availableMissing() {
        #expect(effective(headroom: 1.2, available: nil) == 1.2)
    }

    @Test("AvailableHeadroom이 0, 음수, NaN, 무한대면 Headroom 그대로")
    func availableInvalid() {
        for bad in [0, -1, -0.0, .nan, .infinity, -.infinity] as [Double] {
            #expect(effective(headroom: 1.2, available: bad) == 1.2, "available = \(bad)")
        }
    }

    @Test("Headroom이 없으면 nil이다. AvailableHeadroom만 있어도 마찬가지")
    func headroomMissing() {
        #expect(effective(headroom: nil, available: 1.0) == nil)
        #expect(effective(headroom: nil, available: nil) == nil)
    }
}
