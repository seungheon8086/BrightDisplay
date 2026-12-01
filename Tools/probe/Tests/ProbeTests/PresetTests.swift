import Foundation
import Testing
@testable import probe

// probe preset의 순수한 부분: 인자 풀이, 사전 형 검사, ID 고르기, 되돌리는 명령 글자. (#102)
// 비공개 함수 호출과 화면 변경은 테스트하지 않는다(사용자가 직접 실행).

@Suite("preset 인자 풀이")
struct PresetArgumentsTests {
    @Test("list와 list --keys")
    func list() {
        #expect(PresetArguments.parse(["list"]) == .success(.list(showKeys: false)))
        #expect(PresetArguments.parse(["list", "--keys"]) == .success(.list(showKeys: true)))
    }

    @Test("set <id>")
    func set() {
        #expect(PresetArguments.parse(["set", "b090775a"]) == .success(.set(uniqueID: "b090775a")))
    }

    @Test("잘못된 인자는 거부한다", arguments: [
        [], ["bogus"], ["list", "--key"], ["list", "--keys", "--keys"], ["list", "x"],
        ["set"], ["set", ""], ["set", "a", "b"], ["set", "--keys"], ["set", "-1"],
    ] as [[String]])
    func rejects(arguments: [String]) {
        guard case .failure = PresetArguments.parse(arguments) else {
            Issue.record("\(arguments)가 받아들여짐")
            return
        }
    }
}

@Suite("preset 사전 형 검사")
struct PresetSlotTests {
    /// 가짜 사전. Swift 값이 CF 값으로 넘어간다(문자열 → CFString, Bool → CFBoolean, 숫자 → CFNumber, Data → CFData).
    private func dictionary(_ entries: [String: Any]) -> CFDictionary {
        entries as CFDictionary
    }

    @Test("유효한 칸 (ID가 문자열)")
    func validWithStringID() {
        let slot = PresetSlot.parse(index: 3, dictionary: dictionary([
            "PresetValid": true, "PresetName": "Photography", "PresetUniqueID": "abc-123",
        ]))
        #expect(slot == .valid(PresetInfo(index: 3, uniqueID: "abc-123", name: "Photography")))
    }

    @Test("유효한 칸 (ID가 16바이트 데이터 → 소문자 16진수 32글자)")
    func validWithDataID() {
        let bytes = Data([0x58, 0x62, 0x77, 0x42, 0xa5, 0x0b, 0x43, 0xf0, 0xbf, 0xba, 0xb7, 0x25, 0x62, 0x8f, 0xcb, 0xc7])
        let slot = PresetSlot.parse(index: 0, dictionary: dictionary([
            "PresetValid": true, "PresetName": "XDR", "PresetUniqueID": bytes,
        ]))
        #expect(slot == .valid(PresetInfo(index: 0, uniqueID: "58627742a50b43f0bfbab725628fcbc7", name: "XDR")))
    }

    @Test("PresetValid가 false면 빈 칸이고, 다른 키가 없어도 된다")
    func invalid() {
        #expect(PresetSlot.parse(index: 7, dictionary: dictionary(["PresetValid": false])) == .invalid(index: 7))
    }

    @Test("PresetValid가 0·1 숫자여도 받는다")
    func validAsNumber() {
        #expect(PresetSlot.parse(index: 1, dictionary: dictionary(["PresetValid": 0])) == .invalid(index: 1))
        let slot = PresetSlot.parse(index: 1, dictionary: dictionary(["PresetValid": 1, "PresetName": "n", "PresetUniqueID": "id"]))
        #expect(slot == .valid(PresetInfo(index: 1, uniqueID: "id", name: "n")))
    }

    @Test("사전이 없으면 읽지 못한 칸")
    func missingDictionary() {
        guard case .unreadable(let index, _) = PresetSlot.parse(index: 4, dictionary: nil) else {
            Issue.record("읽지 못한 칸이 아님")
            return
        }
        #expect(index == 4)
    }

    /// 읽혀서는 안 되는 사전들. (`@Test` 인자는 Sendable이어야 해서 번호로 고른다.)
    static var unreadableCases: [(why: String, entries: [String: Any])] { [
        ("PresetValid 없음", [:]),
        ("PresetValid가 불이 아님", ["PresetValid": "yes"]),
        ("PresetValid가 0·1이 아닌 숫자", ["PresetValid": 2]),
        ("이름 없음", ["PresetValid": true, "PresetUniqueID": "id"]),
        ("이름이 문자열이 아님", ["PresetValid": true, "PresetName": 42, "PresetUniqueID": "id"]),
        ("ID 없음", ["PresetValid": true, "PresetName": "n"]),
        ("ID가 빈 문자열", ["PresetValid": true, "PresetName": "n", "PresetUniqueID": ""]),
        ("ID가 빈 데이터", ["PresetValid": true, "PresetName": "n", "PresetUniqueID": Data()]),
        ("ID가 숫자", ["PresetValid": true, "PresetName": "n", "PresetUniqueID": 7]),
    ] }

    @Test("빠진 키와 형이 다른 값은 읽지 못한 칸이다", arguments: PresetSlotTests.unreadableCases.indices)
    func unreadable(caseIndex: Int) {
        let testCase = Self.unreadableCases[caseIndex]
        guard case .unreadable = PresetSlot.parse(index: 0, dictionary: testCase.entries as CFDictionary) else {
            Issue.record("\(testCase.why): 읽혔음")
            return
        }
    }
}

@Suite("preset ID 고르기")
struct PresetSelectionTests {
    private let first = PresetInfo(index: 0, uniqueID: "aaa", name: "A")
    private let second = PresetInfo(index: 1, uniqueID: "bbb", name: "B")

    @Test("0개: 없음")
    func none() {
        let slots: [PresetSlot] = [.valid(first), .invalid(index: 1)]
        #expect(PresetSelection.select(uniqueID: "zzz", in: slots) == .notFound)
    }

    @Test("1개: 그 칸")
    func one() {
        let slots: [PresetSlot] = [.valid(first), .valid(second), .invalid(index: 2)]
        #expect(PresetSelection.select(uniqueID: "bbb", in: slots) == .found(second))
    }

    @Test("2개: 모호함, 칸 번호를 모두 담는다")
    func two() {
        let duplicate = PresetInfo(index: 5, uniqueID: "aaa", name: "A 복사본")
        let slots: [PresetSlot] = [.valid(first), .valid(second), .valid(duplicate)]
        #expect(PresetSelection.select(uniqueID: "aaa", in: slots) == .ambiguous([first, duplicate]))
    }

    @Test("이름이나 일부 글자로는 맞지 않는다")
    func exactOnly() {
        let slots: [PresetSlot] = [.valid(first)]
        #expect(PresetSelection.select(uniqueID: "A", in: slots) == .notFound)
        #expect(PresetSelection.select(uniqueID: "aa", in: slots) == .notFound)
        #expect(PresetSelection.select(uniqueID: "AAA", in: slots) == .notFound)
    }

    @Test("읽지 못한 칸과 빈 칸은 맞추지 않는다")
    func skipsUnusable() {
        let slots: [PresetSlot] = [.unreadable(index: 0, reason: "x"), .invalid(index: 1)]
        #expect(PresetSelection.select(uniqueID: "aaa", in: slots) == .notFound)
    }
}

@Suite("preset 출력 글자")
struct PresetTextTests {
    @Test("되돌리는 명령: 안전한 글자는 그대로, 아니면 작은따옴표")
    func restoreCommand() {
        #expect(PresetCommand.restoreCommand(for: "58627742a50b43f0bfbab725628fcbc7") == "swift run probe preset set 58627742a50b43f0bfbab725628fcbc7")
        #expect(PresetCommand.shellQuoted("a b") == "'a b'")
        #expect(PresetCommand.shellQuoted("it's") == "'it'\\''s'")
        #expect(PresetCommand.shellQuoted("") == "''")
        #expect(PresetCommand.shellQuoted("$(x)") == "'$(x)'")
    }

    @Test("없는 ID 메시지: 대문자로 넣어도 맞춰 주지 않고, 목록에 나온 글자(소문자 16진수)를 넣으라고 안내한다")
    func notFound() {
        let message = PresetCommand.notFoundMessage(uniqueID: "B090775A2E2444DBB1EEE57BFCB0B57A")
        #expect(message.contains("B090775A2E2444DBB1EEE57BFCB0B57A"))
        #expect(message.contains("probe preset list"))
        #expect(message.contains("소문자 16진수 32글자"))
    }

    @Test("--keys 값: 형 이름과 짧게 자른 글자")
    func keyDump() {
        let long = String(repeating: "가", count: 200)
        let dictionary = ["B": true, "A": long, "C": 1.5, "D": Data([1, 2, 255]), "E": [1, 2]] as [String: Any] as CFDictionary
        let lines = PresetKeyDump.lines(of: dictionary)
        #expect(lines.map(\.key) == ["A", "B", "C", "D", "E"])
        #expect(lines.map(\.typeName) == ["CFString", "CFBoolean", "CFNumber", "CFData", "CFArray"])
        #expect(lines[0].valueText.count == PresetKeyDump.maximumValueLength + 1)  // 80글자 + …
        #expect(lines[0].valueText.hasSuffix("…"))
        #expect(lines[1].valueText == "true")
        #expect(lines[3].valueText == "<3바이트> 0102ff")
        #expect(lines[4].valueText == "<원소 2개>")
    }

    @Test("결과 글자와 종료 판단")
    func outcome() {
        #expect(PresetOutcome.confirmed(milliseconds: 120.34, setterReturned: true).text.contains("120.3ms"))
        #expect(PresetOutcome.confirmed(milliseconds: 1, setterReturned: false).text.contains("false"))
        #expect(PresetOutcome.confirmed(milliseconds: 1, setterReturned: true).isConfirmed)
        #expect(!PresetOutcome.unconfirmed.isConfirmed)
        #expect(!PresetOutcome.rejected.isConfirmed)
    }
}
