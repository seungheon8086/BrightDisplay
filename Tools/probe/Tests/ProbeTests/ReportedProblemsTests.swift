import Testing
@testable import probe

@Suite("watch 알림: 소스와 이유의 조합마다 처음 한 번")
struct ReportedProblemsTests {
    @Test("처음 보는 이유는 쓴다")
    func firstReason() {
        var reported = ReportedProblems()
        #expect(reported.record(["키 없음: A"], from: "cbd.") == ["키 없음: A"])
    }

    @Test("같은 소스의 같은 이유는 다시 쓰지 않는다")
    func sameSourceSameReason() {
        var reported = ReportedProblems()
        _ = reported.record(["키 없음: A"], from: "cbd.")
        #expect(reported.record(["키 없음: A"], from: "cbd.").isEmpty)
    }

    @Test("같은 소스의 새 이유는 쓴다 (이미 쓴 이유와 함께 들어와도 새 것만, 들어온 순서대로)")
    func sameSourceNewReason() {
        var reported = ReportedProblems()
        _ = reported.record(["키 없음: A"], from: "cbd.")
        #expect(reported.record(["키 없음: A", "시간 초과", "종료 코드 1"], from: "cbd.") == ["시간 초과", "종료 코드 1"])
    }

    @Test("다른 소스의 같은 이유는 쓴다")
    func otherSourceSameReason() {
        var reported = ReportedProblems()
        _ = reported.record(["내장 디스플레이를 찾을 수 없음"], from: "ds.")
        #expect(reported.record(["내장 디스플레이를 찾을 수 없음"], from: "screen.") == ["내장 디스플레이를 찾을 수 없음"])
    }
}
