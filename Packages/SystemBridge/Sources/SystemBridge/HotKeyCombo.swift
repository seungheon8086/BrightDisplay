// 출처: MonitorTool/MonitorTool/Support/HotKeyCombo.swift, Support/GlobalHotKey.swift (MonitorTool 커밋 38440ec, 사용자 본인 코드)
// 바꾼 것: 공개 타입으로 하고 주석을 "~다"체로 고쳤다. 기본값을 이 앱의 긴급 키(⌃⌥⌘B)로 했다.
// 키 이름을 입력 글자 대신 키 번호로 만든다(한글 입력 대비).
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

    /// 누른 키의 번호로 만든다. 이름은 `keyName(for:layoutLookup:)`의 순서로 정한다. 입력한 글자는 보지 않는다.
    /// 영문 자판을 읽기 때문에 메인 스레드에서 불러야 한다(`asciiLayoutCharacter(for:)` 참고).
    @MainActor
    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        let name = Self.keyName(for: keyCode) { Self.asciiLayoutCharacter(for: $0) }
        self.init(keyCode: keyCode, carbonModifiers: carbonModifiers, keyName: name)
    }

    /// 키 번호로 화면에 보일 이름을 만든다. 순서:
    /// 1. 특수 키 이름 표(Space, ←, F5 …)와 숫자 패드 이름 표
    /// 2. `layoutLookup`이 돌려준 영문 자판의 글자(대문자로). nil·빈 글자·제어 문자면 건너뛴다
    /// 3. 미국 자판 고정 표(A–Z, 0–9, 기호)
    /// 4. "키 N"
    ///
    /// 숫자 패드는 영문 자판에서도 위쪽 숫자 줄과 같은 글자가 나와서 헷갈리지 않게 2번보다 먼저 이름 표에서 찾는다.
    /// - Parameter layoutLookup: 키 번호 → 영문 자판의 글자. 실제는 `asciiLayoutCharacter(for:)`. 테스트에서 바꿔 넣는다.
    public static func keyName(for keyCode: UInt32, layoutLookup: (UInt32) -> String?) -> String {
        let code = Int(keyCode)
        if let name = specialKeyNames[code] ?? keypadKeyNames[code] { return name }
        if let typed = layoutLookup(keyCode)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
           !typed.isEmpty,
           !typed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return typed
        }
        return ansiKeyNames[code] ?? "키 \(keyCode)"
    }

    /// 지금 쓸 수 있는 영문 자판에서 그 키 번호의 글자를 읽는다(수정키 없음). 못 읽으면 nil이다.
    ///
    /// 한글 같은 입력 소스를 쓰는 중이어도 `TISCopyCurrentASCIICapableKeyboardLayoutInputSource()`는 영문 자판을 돌려주므로
    /// 입력 언어와 상관없이 같은 글자가 나온다. 공개 Carbon API이고 읽기만 한다.
    /// TIS 함수는 메인 스레드에서 불러야 해서 `@MainActor`다.
    @MainActor
    public static func asciiLayoutCharacter(for keyCode: UInt32) -> String? {
        guard keyCode <= UInt32(UInt16.max),
              let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let layoutData = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }

        var deadKeyState: UInt32 = 0
        var characters = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            UCKeyTranslate(
                layout,
                UInt16(keyCode),
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                characters.count,
                &length,
                &characters
            )
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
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

    /// 숫자 패드 키: 키 번호 → 화면 이름
    private static let keypadKeyNames: [Int: String] = [
        kVK_ANSI_Keypad0: "숫자 패드 0",
        kVK_ANSI_Keypad1: "숫자 패드 1",
        kVK_ANSI_Keypad2: "숫자 패드 2",
        kVK_ANSI_Keypad3: "숫자 패드 3",
        kVK_ANSI_Keypad4: "숫자 패드 4",
        kVK_ANSI_Keypad5: "숫자 패드 5",
        kVK_ANSI_Keypad6: "숫자 패드 6",
        kVK_ANSI_Keypad7: "숫자 패드 7",
        kVK_ANSI_Keypad8: "숫자 패드 8",
        kVK_ANSI_Keypad9: "숫자 패드 9",
        kVK_ANSI_KeypadDecimal: "숫자 패드 .",
        kVK_ANSI_KeypadMultiply: "숫자 패드 *",
        kVK_ANSI_KeypadPlus: "숫자 패드 +",
        kVK_ANSI_KeypadClear: "숫자 패드 Clear",
        kVK_ANSI_KeypadDivide: "숫자 패드 /",
        kVK_ANSI_KeypadEnter: "숫자 패드 Enter",
        kVK_ANSI_KeypadMinus: "숫자 패드 -",
        kVK_ANSI_KeypadEquals: "숫자 패드 =",
    ]

    /// 영문 자판을 못 읽을 때 쓰는 미국 자판 고정 표: 키 번호 → 글자
    private static let ansiKeyNames: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E",
        kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J",
        kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O",
        kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y",
        kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Grave: "`", kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=",
        kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]", kVK_ANSI_Backslash: "\\",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
        kVK_ANSI_Slash: "/",
    ]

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
