// 출처: MonitorTool/MonitorTool/Support/HotKeyCombo.swift, Support/GlobalHotKey.swift (MonitorTool 커밋 38440ec, 사용자 본인 코드)
// 바꾼 것: 공개 타입으로 하고 주석을 "~다"체로 고쳤다. 기본값을 이 앱의 긴급 키(⌃⌥⌘B)로 했다.
// `carbonModifiers(from:)`는 `GlobalHotKey`에서 이 타입으로 옮겼다. 메뉴 키(`menuKeyEquivalent`)와 `modifierFlags(fromCarbon:)`는 가져오지 않았다.

import AppKit
import Carbon.HIToolbox

/// 전역 단축키 하나. 키보드의 물리 키 번호와 보조 키를 함께 든다. (예: ⌃⌥⌘B)
///
/// `settings.json`에는 기본 Codable 모양 그대로 들어간다: `{"carbonModifiers": 6400, "keyCode": 11, "keyName": "B"}`
public struct HotKeyCombo: Codable, Hashable, Sendable {
    /// 물리 키 번호(Carbon 가상 키 코드, 예: B = `kVK_ANSI_B`). 입력 언어를 바꿔도 같은 자리의 키다.
    public var keyCode: UInt32
    /// 보조 키의 Carbon 값(`controlKey`·`optionKey`·`shiftKey`·`cmdKey`를 합친 값)
    public var carbonModifiers: UInt32
    /// 화면에 보일 키 이름(예: B, F5, ←)
    public var keyName: String

    /// 긴급 해제의 기본 조합 ⌃⌥⌘B
    public static let emergencyDefault = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_B),
        carbonModifiers: UInt32(controlKey | optionKey | cmdKey),
        keyName: "B"
    )

    public init(keyCode: UInt32, carbonModifiers: UInt32, keyName: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.keyName = keyName
    }

    /// 누른 키로 만든다. 특수 키는 이름 표에서 찾고, 나머지는 입력된 글자를 대문자로 쓴다. 글자가 비면 "키 N"이다.
    public init(keyCode: UInt32, carbonModifiers: UInt32, characters: String) {
        let typed = characters.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let name = Self.specialKeyNames[Int(keyCode)] ?? (typed.isEmpty ? "키 \(keyCode)" : typed)
        self.init(keyCode: keyCode, carbonModifiers: carbonModifiers, keyName: name)
    }

    /// "⌃⌥⌘B" (macOS 순서: ⌃ ⌥ ⇧ ⌘)
    public var displayText: String {
        var text = ""
        if carbonModifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + keyName
    }

    /// ⌃·⌥·⌘ 중 하나 이상이 들어 있는가. ⇧만 붙은 조합은 글자 입력과 겹쳐서 단축키로 쓰지 않는다.
    public var hasRequiredModifier: Bool {
        carbonModifiers & UInt32(controlKey | optionKey | cmdKey) != 0
    }

    /// `NSEvent`의 보조 키를 Carbon 값으로 바꾼다. ⌘·⌥·⌃·⇧ 넷만 보고, Caps Lock·Fn 같은 표시는 버린다.
    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    /// 이름으로 보일 특수 키: 키 번호 → 화면 이름
    private static let specialKeyNames: [Int: String] = [
        kVK_Space: "Space",
        kVK_Return: "↩",
        kVK_Tab: "⇥",
        kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←",
        kVK_RightArrow: "→",
        kVK_UpArrow: "↑",
        kVK_DownArrow: "↓",
        kVK_F1: "F1",
        kVK_F2: "F2",
        kVK_F3: "F3",
        kVK_F4: "F4",
        kVK_F5: "F5",
        kVK_F6: "F6",
        kVK_F7: "F7",
        kVK_F8: "F8",
        kVK_F9: "F9",
        kVK_F10: "F10",
        kVK_F11: "F11",
        kVK_F12: "F12",
    ]
}
