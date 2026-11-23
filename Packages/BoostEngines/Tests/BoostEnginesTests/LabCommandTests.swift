import Testing
@testable import overlay_lab

/// 테스트 5-2. 터미널 명령 해석
@Suite("터미널 명령 해석")
struct LabCommandTests {
    @Test("명령마다 해석", arguments: [
        ("k 1.25", LabCommand.factor(1.25)),
        ("edr 2", .headroomOnly(2)),
        ("nits 750", .nits(750)),
        ("nits -3", .nits(-3)),
        ("k 3", .factor(3)),  // 범위 검사는 엔진이 한다.
        ("off", .off),
        ("status", .status),
        ("quit", .quit),
        ("", .extend),
        ("   \t", .extend),
        ("  K   1.5  ", .factor(1.5)),
        ("EDR 1.25", .headroomOnly(1.25)),
        ("k inf", .factor(.infinity)),
    ])
    func parses(line: String, expected: LabCommand) {
        #expect(LabCommand.parse(line) == .success(expected))
    }

    @Test("nan도 숫자로 읽어 엔진에 넘긴다")
    func parsesNaN() {
        guard case .success(.nits(let value)) = LabCommand.parse("nits nan") else {
            Issue.record("nits nan을 해석하지 못했다")
            return
        }
        #expect(value.isNaN)
    }

    @Test("해석할 수 없는 줄", arguments: [
        ("foo", LabCommand.ParseError.unknownCommand("foo")),
        ("k", .missingNumber(command: "k")),
        ("edr", .missingNumber(command: "edr")),
        ("k abc", .notANumber(command: "k", text: "abc")),
        ("k 1,25", .notANumber(command: "k", text: "1,25")),
        ("k 1 2", .extraArguments(command: "k")),
        ("off now", .extraArguments(command: "off")),
        ("quit 0", .extraArguments(command: "quit")),
    ])
    func rejects(line: String, expected: LabCommand.ParseError) {
        #expect(LabCommand.parse(line) == .failure(expected))
    }
}
