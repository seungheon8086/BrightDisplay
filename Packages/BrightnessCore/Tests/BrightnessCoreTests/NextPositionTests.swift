import Testing
@testable import BrightnessCore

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

    @Test("단계 경계가 아닌 0.37에서 위로 가면 0.4325 (잠정 동작)")
    func offGridAddsExactStep() {
        #expect(nextPosition(from: 0.37, direction: .up, fine: false) == 0.4325)
    }

    @Test("NaN이면 nil", arguments: [false, true])
    func nanIsRejected(fine: Bool) {
        #expect(nextPosition(from: .nan, direction: .up, fine: fine) == nil)
        #expect(nextPosition(from: .nan, direction: .down, fine: fine) == nil)
    }
}
