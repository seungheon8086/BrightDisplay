import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import SystemBridge

/// 긴급 키 조합 (#90). 실제 `RegisterEventHotKey`는 부르지 않는다.
@Suite("HotKeyCombo (표시·수정키 규칙·NSEvent 변환)")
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
        #expect(HotKeyCombo(keyCode: UInt32(kVK_Space), carbonModifiers: command, characters: " ").displayText == "⌘Space")
        #expect(HotKeyCombo(keyCode: UInt32(kVK_LeftArrow), carbonModifiers: control, characters: "\u{F702}").displayText == "⌃←")
        #expect(HotKeyCombo(keyCode: UInt32(kVK_F5), carbonModifiers: option, characters: "\u{F708}").displayText == "⌥F5")
    }

    @Test("1. displayText: 글자 키는 대문자, 글자가 비면 '키 N'")
    func characterKeys() {
        #expect(HotKeyCombo(keyCode: UInt32(kVK_ANSI_E), carbonModifiers: control | command, characters: "e").displayText == "⌃⌘E")
        #expect(HotKeyCombo(keyCode: 200, carbonModifiers: command, characters: "").displayText == "⌘키 200")
        #expect(HotKeyCombo(keyCode: 200, carbonModifiers: command, characters: "  ").displayText == "⌘키 200")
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
