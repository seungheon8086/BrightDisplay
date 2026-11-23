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

    @Test("note: 줄 전체에서 note 뒤 글을 그대로 받는다", arguments: [
        ("note white", LabCommand.note("white")),
        ("note white-brief", .note("white-brief")),
        ("note 켜는 순간 흰 화면, 2초 뒤 복구", .note("켜는 순간 흰 화면, 2초 뒤 복구")),
        ("note a   b \"c\"", .note("a   b \"c\"")),  // 글 안의 공백·따옴표는 그대로
        ("  note   ok  ", .note("ok")),  // 앞뒤 공백만 뗀다.
        ("NOTE x", .note("x")),
        ("Note Ok K 1.5", .note("Ok K 1.5")),  // 글은 대소문자를 바꾸지 않고, 명령처럼 해석하지 않는다.
    ])
    func parsesNote(line: String, expected: LabCommand) {
        #expect(LabCommand.parse(line) == .success(expected))
    }

    @Test("note에 글이 없으면 인자 빠짐 오류", arguments: ["note", "NOTE", "  note  ", "note \t "])
    func rejectsEmptyNote(line: String) {
        #expect(LabCommand.parse(line) == .failure(.missingText(command: "note")))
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
