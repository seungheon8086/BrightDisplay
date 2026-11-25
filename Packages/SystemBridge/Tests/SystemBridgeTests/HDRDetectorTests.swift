import Testing
@testable import SystemBridge

@Suite("HDR 감지 (headroom 문턱)")
struct HDRDetectorTests {
    let now = ContinuousClock.now
    let detector = HeadroomThresholdDetector()

    func snapshot(screen: Double?, requested: Double?, age: Duration = .zero) -> DisplaySnapshot {
        DisplaySnapshot(takenAt: now, screenHeadroom: screen, cbdRequestedHeadroom: requested.map { Timed($0, readAt: now - age) })
    }

    @Test("HDR이 없을 때의 1.2는 HDR이 아니고, 문턱 1.5는 넘어야 HDR이다", arguments: [
        (1.2, 1.2, false), (1.5, 1.2, false), (1.5001, 1.2, true), (1.2, 16.0, true), (7.4, 16.0, true),
    ])
    func threshold(screen: Double, requested: Double, expected: Bool) {
        #expect(detector.isHDRVisible(in: snapshot(screen: screen, requested: requested)) == expected)
    }

    @Test("값이 하나만 있으면 그것으로, 하나도 없으면 nil")
    func missing() {
        #expect(detector.isHDRVisible(in: snapshot(screen: nil, requested: nil)) == nil)
        #expect(detector.isHDRVisible(in: snapshot(screen: 2, requested: nil)) == true)
        #expect(detector.isHDRVisible(in: snapshot(screen: nil, requested: 16)) == true)
    }

    @Test("2초 넘은 RequestedHeadroom은 쓰지 않는다")
    func staleRequested() {
        #expect(detector.isHDRVisible(in: snapshot(screen: 1.2, requested: 16, age: .seconds(2))) == true)
        #expect(detector.isHDRVisible(in: snapshot(screen: 1.2, requested: 16, age: .milliseconds(2001))) == false)
        #expect(detector.isHDRVisible(in: snapshot(screen: nil, requested: 16, age: .seconds(3))) == nil)
    }

    @Test("requireBoth면 둘 다 넘어야 HDR이다")
    func requireBoth() {
        let both = HeadroomThresholdDetector(requireBoth: true)
        #expect(both.isHDRVisible(in: snapshot(screen: 1.2, requested: 16)) == false)
        #expect(both.isHDRVisible(in: snapshot(screen: 2, requested: 16)) == true)
    }
}
