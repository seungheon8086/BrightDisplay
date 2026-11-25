import CoreGraphics

/// 탭 콜백이 받은 사건을 CoreGraphics·AppKit 타입 없이 나타낸 것. 테스트가 이것을 직접 넣는다. (R6 B)
enum TapInput: Equatable {
    /// 시스템 정의 사건(`NX_SYSDEFINED` = 14)
    case systemDefined(subtype: Int16, data1: Int, flags: UInt64, timestampNanoseconds: UInt64)
    /// 일반 키 사건. 진단 옵션을 켰을 때만 온다.
    case keyboard(keyCode: Int64, isDown: Bool, isRepeat: Bool, flags: UInt64, timestampNanoseconds: UInt64)
    /// `kCGEventTapDisabledByTimeout`, `kCGEventTapDisabledByUserInput`
    case tapTurnedOff(BrightnessKeyTapOffCause)
    /// 그 밖의 사건. 늘 넘긴다.
    case other
}

/// 시스템 정의 사건의 `data1`을 푼 값
///
/// 배치는 Apple 문서가 없는 널리 알려진 해석이다(`docs/research/brightness-keys.md` §2).
/// - 위 16비트: 키 종류(`NX_KEYTYPE_*`)
/// - 아래 16비트 중 위 8비트: 0xA 누름, 0xB 뗌
/// - 맨 아래 비트: 반복
struct AuxKeyData: Equatable {
    var keyType: Int
    var isDown: Bool
    var isRepeat: Bool

    /// `NX_SUBTYPE_AUX_CONTROL_BUTTONS` (IOLLEvent.h)
    static let auxControlButtonsSubtype: Int16 = 8
    /// `NX_KEYTYPE_BRIGHTNESS_UP`, `NX_KEYTYPE_BRIGHTNESS_DOWN` (ev_keymap.h)
    static let brightnessUp = 2
    static let brightnessDown = 3
    /// `NX_KEYTYPE_ILLUMINATION_UP`·`DOWN`·`TOGGLE` (ev_keymap.h). 기록만 한다.
    static let illuminationTypes: Set<Int> = [21, 22, 23]

    init(keyType: Int, isDown: Bool, isRepeat: Bool) {
        self.keyType = keyType
        self.isDown = isDown
        self.isRepeat = isRepeat
    }

    /// 하위 종류가 8이 아니거나, 누름·뗌 값이 0xA·0xB가 아니면 nil
    init?(subtype: Int16, data1: Int) {
        guard subtype == Self.auxControlButtonsSubtype else { return nil }
        let word = UInt32(truncatingIfNeeded: data1)
        let flags = word & 0xFFFF
        switch (flags & 0xFF00) >> 8 {
        case 0xA: isDown = true
        case 0xB: isDown = false
        default: return nil
        }
        keyType = Int((word & 0xFFFF_0000) >> 16)
        isRepeat = flags & 0x1 == 1
    }

    var direction: BrightnessKeyDirection? {
        switch keyType {
        case Self.brightnessUp: .up
        case Self.brightnessDown: .down
        default: nil
        }
    }

    var isIllumination: Bool { Self.illuminationTypes.contains(keyType) }
}

/// 밝기 키로 알려진 일반 키 코드(144 위, 145 아래). 진단용으로 기록만 하고 처리 함수에는 보내지 않는다. (R6 B 제안 5)
enum BrightnessKeyCodes {
    static let diagnostic: Set<Int64> = [144, 145]
}

extension BrightnessKeyModifiers {
    /// `CGEventFlags` 원값에서 수식키를 꺼낸다.
    init(eventFlags: UInt64) {
        let flags = CGEventFlags(rawValue: eventFlags)
        var modifiers: BrightnessKeyModifiers = []
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        if flags.contains(.maskSecondaryFn) { modifiers.insert(.function) }
        self = modifiers
    }
}
