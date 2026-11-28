import Testing
@testable import probe

@Suite("ramp 인자 풀이")
struct RampArgumentsTests {
    @Test("인자가 없으면 30초")
    func defaultSeconds() {
        #expect(RampArguments.parse([]) == .success(RampArguments(seconds: 30)))
    }

    @Test("5–120 정수는 받는다 (경계 포함)", arguments: [5, 6, 30, 119, 120])
    func accepts(seconds: Int) {
        #expect(RampArguments.parse([String(seconds)]) == .success(RampArguments(seconds: seconds)))
    }

    @Test("범위 밖과 정수가 아닌 것은 거부한다", arguments: ["4", "121", "0", "-5", "abc", "1.5", "", "30s", "1e2", "9999999999999999999999"])
    func rejects(text: String) {
        guard case .failure = RampArguments.parse([text]) else {
            Issue.record("\(text)가 받아들여짐")
            return
        }
    }

    @Test("남는 낱말이 있으면 거부한다")
    func rejectsExtra() {
        guard case .failure = RampArguments.parse(["30", "extra"]) else {
            Issue.record("남는 낱말이 받아들여짐")
            return
        }
        guard case .failure = RampArguments.parse(["--seconds", "30"]) else {
            Issue.record("옵션 모양이 받아들여짐")
            return
        }
    }
}
