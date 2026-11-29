import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import SystemBridge

/// 긴급 키 조합 (#90). 실제 `RegisterEventHotKey`는 부르지 않는다.
@Suite("HotKeyCombo (표시·키 이름·수정키 규칙·NSEvent 변환)")
@MainActor
struct HotKeyComboTests {
    private let control = UInt32(controlKey)
    private let option = UInt32(optionKey)
    private let shift = UInt32(shiftKey)
    private let command = UInt32(cmdKey)

    // MARK: 1. displayText

    @Test("1. displayText: ⌃⌥⇧⌘ 순서로 쓰고, 기본 조합은 ⌃⌥⌘B")
    func displayOrder() {
        let all = HotKeyCombo(keyCode: UInt32(kVK_ANSI_X), carbonModifiers: command | shift | option | control, keyName: "X")
        #expect(all.displayText == "⌃⌥⇧⌘X")
        #expect(HotKeyCombo.emergencyDefault.displayText == "⌃⌥⌘B")
    }

    @Test("1. displayText: 이름 표의 키(Space, ←, F5)")
    func specialKeyNames() {
        #expect(HotKeyCombo(keyCode: UInt32(kVK_Space), carbonModifiers: command).displayText == "⌘Space")
        #expect(HotKeyCombo(keyCode: UInt32(kVK_LeftArrow), carbonModifiers: control).displayText == "⌃←")
        #expect(HotKeyCombo(keyCode: UInt32(kVK_F5), carbonModifiers: option).displayText == "⌥F5")
    }

    @Test("1. displayText: 글자 키는 키 번호로 만든 대문자 이름")
    func characterKeys() {
        #expect(HotKeyCombo(keyCode: UInt32(kVK_ANSI_E), carbonModifiers: control | command).displayText.hasPrefix("⌃⌘"))
        #expect(HotKeyCombo(keyCode: 200, carbonModifiers: command).displayText == "⌘키 200")
    }

    // MARK: 키 이름 (키 번호로 만든다)

    /// 영문 자판 읽기를 바꿔 넣는 가짜
    private func lookup(_ answer: String?) -> (UInt32) -> String? {
        { _ in answer }
    }

    @Test("키 이름 1. 고정 표: 자판을 못 읽을 때 E, B, 1, /")
    func fixedTable() {
        let none = lookup(nil)
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_ANSI_E), layoutLookup: none) == "E")
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_ANSI_B), layoutLookup: none) == "B")
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_ANSI_1), layoutLookup: none) == "1")
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_ANSI_Slash), layoutLookup: none) == "/")
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_ANSI_Backslash), layoutLookup: none) == "\\")
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_ANSI_Grave), layoutLookup: none) == "`")
    }

    @Test("키 이름 2. 자판 읽기가 'e'를 주면 'E', nil·빈 글자·제어 문자면 고정 표, 표에도 없으면 '키 N'")
    func layoutThenFixedThenNumber() {
        let e = UInt32(kVK_ANSI_E)
        #expect(HotKeyCombo.keyName(for: e, layoutLookup: lookup("e")) == "E")
        // 자판이 다른 글자를 주면 그 글자를 따른다(예: Dvorak에서 같은 키가 '.').
        #expect(HotKeyCombo.keyName(for: e, layoutLookup: lookup(".")) == ".")
        #expect(HotKeyCombo.keyName(for: e, layoutLookup: lookup(nil)) == "E")
        #expect(HotKeyCombo.keyName(for: e, layoutLookup: lookup("")) == "E")
        #expect(HotKeyCombo.keyName(for: e, layoutLookup: lookup("  ")) == "E")
        #expect(HotKeyCombo.keyName(for: e, layoutLookup: lookup("\u{1}")) == "E")
        #expect(HotKeyCombo.keyName(for: 200, layoutLookup: lookup(nil)) == "키 200")
        #expect(HotKeyCombo.keyName(for: 200, layoutLookup: lookup("")) == "키 200")
        #expect(HotKeyCombo.keyName(for: 200, layoutLookup: lookup("\u{1}")) == "키 200")
        #expect(HotKeyCombo.keyName(for: 200, layoutLookup: lookup("x")) == "X")
    }

    @Test("키 이름 3. 특수 키는 자판 읽기보다 이름 표가 먼저")
    func specialBeforeLayout() {
        let wrong = lookup("x")
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_Space), layoutLookup: wrong) == "Space")
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_F5), layoutLookup: wrong) == "F5")
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_LeftArrow), layoutLookup: wrong) == "←")
    }

    @Test("키 이름 3. 숫자 패드는 위쪽 숫자 줄과 헷갈리지 않게 이름 표가 먼저")
    func keypadBeforeLayout() {
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_ANSI_Keypad1), layoutLookup: lookup("1")) == "숫자 패드 1")
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_ANSI_KeypadEnter), layoutLookup: lookup(nil)) == "숫자 패드 Enter")
        #expect(HotKeyCombo.keyName(for: UInt32(kVK_ANSI_1), layoutLookup: lookup("1")) == "1")
    }

    @Test("키 이름 4. 실제 영문 자판 읽기: 입력 소스와 상관없이 영문(ASCII) 글자 하나가 나온다")
    func realASCIILayout() throws {
        // 지금 입력 소스가 한글이어도 통과해야 한다. 영문 자판만 읽기 때문이다.
        for code in [kVK_ANSI_E, kVK_ANSI_B, kVK_ANSI_M] {
            let typed = try #require(HotKeyCombo.asciiLayoutCharacter(for: UInt32(code)), "키 번호 \(code)")
            #expect(typed.count == 1, "키 번호 \(code): \(typed)")
            #expect(typed.unicodeScalars.allSatisfy { $0.isASCII }, "키 번호 \(code): \(typed)")
        }
        // 이름을 만드는 진짜 경로도 한 글자 영문이다.
        let name = HotKeyCombo(keyCode: UInt32(kVK_ANSI_E), carbonModifiers: control | command).keyName
        #expect(name.count == 1 && name.unicodeScalars.allSatisfy { $0.isASCII })
        // 키 번호가 범위를 넘으면 읽지 못하고 죽지 않는다.
        #expect(HotKeyCombo.asciiLayoutCharacter(for: 100_000) == nil)
    }

    @Test("1. 저장 모양: 기본 Codable 그대로, 왕복해도 같다")
    func jsonShape() throws {
        let data = try JSONEncoder().encode(HotKeyCombo.emergencyDefault)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["keyCode"] as? Int == 11)
        #expect(object["carbonModifiers"] as? Int == 6400)
        #expect(object["keyName"] as? String == "B")
        #expect(try JSONDecoder().decode(HotKeyCombo.self, from: data) == .emergencyDefault)
    }

    // MARK: 2. hasRequiredModifier

    @Test("2. 수정키 규칙: ⌃⌥⌘B·⌘B·⌃E·⌥X·⇧⌘X는 받는다")
    func acceptsRequiredModifier() {
        let combos: [UInt32] = [control | option | command, command, control, option, shift | command]
        for modifiers in combos {
            #expect(HotKeyCombo(keyCode: 0, carbonModifiers: modifiers, keyName: "X").hasRequiredModifier, "수정키 \(modifiers)")
        }
    }

    @Test("2. 수정키 규칙: ⇧B와 수정키 없는 B는 거절한다")
    func rejectsWithoutRequiredModifier() {
        #expect(!HotKeyCombo(keyCode: UInt32(kVK_ANSI_B), carbonModifiers: shift, keyName: "B").hasRequiredModifier)
        #expect(!HotKeyCombo(keyCode: UInt32(kVK_ANSI_B), carbonModifiers: 0, keyName: "B").hasRequiredModifier)
    }

    // MARK: 3. carbonModifiers(from:)

    @Test("3. NSEvent 수정키: 넷 각각")
    func eachModifier() {
        #expect(HotKeyCombo.carbonModifiers(from: .command) == command)
        #expect(HotKeyCombo.carbonModifiers(from: .option) == option)
        #expect(HotKeyCombo.carbonModifiers(from: .control) == control)
        #expect(HotKeyCombo.carbonModifiers(from: .shift) == shift)
        #expect(HotKeyCombo.carbonModifiers(from: []) == 0)
    }

    @Test("3. NSEvent 수정키: 넷 다")
    func allModifiers() {
        #expect(HotKeyCombo.carbonModifiers(from: [.command, .option, .control, .shift]) == command | option | control | shift)
    }

    @Test("3. NSEvent 수정키: Caps Lock·Fn 표시는 버린다")
    func ignoresIndicators() {
        #expect(HotKeyCombo.carbonModifiers(from: [.capsLock, .function]) == 0)
        #expect(HotKeyCombo.carbonModifiers(from: [.control, .command, .capsLock, .function]) == control | command)
    }
}
