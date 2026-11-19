import Testing
@testable import BrightnessCore

/// 칸 수 → 위치 (칸 ÷ 16).
private func step(_ steps: Double) -> Double {
    steps / 16
}

@Suite("nextPosition")
struct NextPositionTests {
    @Test("위로 한 칸은 +1/16, 세밀은 +1/64")
    func stepSizes() {
        #expect(nextPosition(from: 0.5, direction: .up, fine: false) == 0.5 + 1.0 / 16.0)
        #expect(nextPosition(from: 0.5, direction: .up, fine: true) == 0.5 + 1.0 / 64.0)
        #expect(nextPosition(from: 0.5, direction: .down, fine: false) == 0.5 - 1.0 / 16.0)
        #expect(nextPosition(from: 0.5, direction: .down, fine: true) == 0.5 - 1.0 / 64.0)
    }

    @Test("1.0에서 위로 가면 1.0625 (부스트 구간 진입)")
    func entersBoostRange() {
        #expect(nextPosition(from: 1.0, direction: .up, fine: false) == 1.0625)
    }

    @Test("2.0에서 위로, 0.0에서 아래로 가면 그 자리를 유지한다", arguments: [false, true])
    func staysAtEnds(fine: Bool) {
        #expect(nextPosition(from: 2.0, direction: .up, fine: fine) == 2.0)
        #expect(nextPosition(from: 0.0, direction: .down, fine: fine) == 0.0)
    }

    @Test("0.0에서 위로 32번 누르면 정확히 2.0 (FR-2의 32단계)")
    func thirtyTwoStepsReachTwo() throws {
        var position = 0.0
        for _ in 0..<32 {
            position = try #require(nextPosition(from: position, direction: .up, fine: false))
        }
        #expect(position == 2.0)
    }

    @Test("세밀 조절로는 128번에 0.0에서 2.0까지 간다")
    func fineStepsReachTwo() throws {
        var position = 0.0
        for _ in 0..<128 {
            position = try #require(nextPosition(from: position, direction: .up, fine: true))
        }
        #expect(position == 2.0)
    }

    @Test("범위 밖 입력은 끝값으로 맞춘 뒤 움직인다")
    func clampsOutOfRange() {
        #expect(nextPosition(from: -1.0, direction: .up, fine: false) == 0.0625)
        #expect(nextPosition(from: -1.0, direction: .down, fine: false) == 0.0)
        #expect(nextPosition(from: 3.0, direction: .down, fine: false) == 1.9375)
        #expect(nextPosition(from: 3.0, direction: .up, fine: false) == 2.0)
        #expect(nextPosition(from: .infinity, direction: .up, fine: false) == 2.0)
        #expect(nextPosition(from: -.infinity, direction: .down, fine: false) == 0.0)
    }

    @Test("NaN이면 nil", arguments: [false, true])
    func nanIsRejected(fine: Bool) {
        #expect(nextPosition(from: .nan, direction: .up, fine: fine) == nil)
        #expect(nextPosition(from: .nan, direction: .down, fine: fine) == nil)
    }

    // MARK: - 칸 사이 위치 (#11, #14)

    @Test(
        "macOS 관찰과 같게 칸에 맞춘 뒤 한 칸 움직인다 (0-2, 0-4)",
        arguments: [
            // 0-2 (#11)
            (11.633, .up, 12),
            (12.653, .up, 13),
            (7.185, .down, 6),
            (12.693, .down, 11),
            (6.930, .down, 6),
            // 0-4 (#13, #14)
            (12.75, .up, 13),
            (12.75, .down, 11),
            (6.75, .up, 7),
            (6.75, .down, 5),
            (12.5, .up, 13),
            (12.5, .down, 11),
        ] as [(Double, BrightnessKeyDirection, Double)]
    )
    func matchesMacOSObservations(from start: Double, direction: BrightnessKeyDirection, to expected: Double) {
        #expect(nextPosition(from: step(start), direction: direction, fine: false) == step(expected))
    }

    @Test("macOS가 저장한 Float 1 ulp 어긋남(14/16 = 0.87499994)은 칸 값으로 보고 움직인다")
    func floatUlpIsSnappedToGrid() {
        let stored = Double(Float(0.875).nextDown)
        #expect(stored != 0.875)
        #expect(nextPosition(from: stored, direction: .up, fine: false) == 15.0 / 16.0)
        #expect(nextPosition(from: stored, direction: .down, fine: false) == 13.0 / 16.0)
        #expect(nextPosition(from: stored, direction: .up, fine: true) == 57.0 / 64.0)
        #expect(nextPosition(from: stored, direction: .down, fine: true) == 55.0 / 64.0)
    }

    @Test("Float 1 ulp 어긋난 14/16에서 세밀 ↑를 72번 누르면 정확히 2.0")
    func fineStepsFromFloatUlpReachTwo() throws {
        var position = Double(Float(0.875).nextDown)
        for _ in 0..<72 {
            position = try #require(nextPosition(from: position, direction: .up, fine: true))
        }
        #expect(position == 2.0)
    }

    @Test("macOS가 실제로 돌려준 Float 값(1/64 칸 값에서 1–2 ulp 어긋남)도 그 값에서처럼 움직인다 (0-4)")
    func matchesMacOSRawFloatValues() {
        // 6.75칸보다 Float 1 ulp 위
        let aboveSixPointSevenFive = 0.4218750298023224
        #expect(aboveSixPointSevenFive == Double(Float(step(6.75)).nextUp))
        #expect(nextPosition(from: aboveSixPointSevenFive, direction: .up, fine: false) == step(7))
        #expect(nextPosition(from: aboveSixPointSevenFive, direction: .down, fine: false) == step(5))

        // 12.5칸보다 Float 2 ulp 아래
        let belowTwelvePointFive = 0.7812498807907104
        #expect(belowTwelvePointFive == Double(Float(step(12.5)).nextDown.nextDown))
        #expect(nextPosition(from: belowTwelvePointFive, direction: .up, fine: false) == step(13))
        #expect(nextPosition(from: belowTwelvePointFive, direction: .down, fine: false) == step(11))
    }

    @Test(
        "ε = 0.125칸 경계 (k + 0.875칸부터 위 칸으로 본다)",
        arguments: [
            (10.86, 11, 9),
            (10.89, 12, 10),
            (10.875, 12, 10),
        ] as [(Double, Double, Double)]
    )
    func epsilonBoundary(start: Double, up: Double, down: Double) {
        #expect(nextPosition(from: step(start), direction: .up, fine: false) == step(up))
        #expect(nextPosition(from: step(start), direction: .down, fine: false) == step(down))
    }

    @Test("ε 경계(k + 0.875칸)는 1/64 칸에 있지 않아, 그보다 Float 1 ulp 아래는 맞추지 않고 아래 칸으로 본다")
    func justBelowEpsilonBoundaryStaysInLowerStep() {
        let start = Double(Float(step(10.875)).nextDown)
        #expect(start != step(10.875))
        #expect(nextPosition(from: start, direction: .up, fine: false) == step(11))
        #expect(nextPosition(from: start, direction: .down, fine: false) == step(9))
    }

    @Test(
        "1.0(100%)과 끝값 근처도 다른 칸과 같은 규칙을 따른다",
        arguments: [
            (15.5, .up, 16),
            (15.95, .up, 17),
            (16.5, .down, 15),
            (16.2, .down, 15),
            (31.95, .up, 32),
            (0.5, .down, 0),
        ] as [(Double, BrightnessKeyDirection, Double)]
    )
    func boundariesFollowSameRule(from start: Double, direction: BrightnessKeyDirection, to expected: Double) {
        #expect(nextPosition(from: step(start), direction: direction, fine: false) == step(expected))
    }

    @Test("세밀 키는 칸 사이에서도 칸에 맞추지 않고 정확히 1/64 움직인다")
    func fineKeyDoesNotSnapOffGrid() {
        let start = step(11.633)
        #expect(nextPosition(from: start, direction: .up, fine: true) == start + 1.0 / 64.0)
        #expect(nextPosition(from: start, direction: .down, fine: true) == start - 1.0 / 64.0)
    }
}
