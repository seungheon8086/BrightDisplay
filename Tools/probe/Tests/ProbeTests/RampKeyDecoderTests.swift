import CoreGraphics
import Testing
@testable import probe

@Suite("ramp 밝기 키 사건 풀이")
struct RampKeyDecoderTests {
    /// data1: 위 16비트 키 종류, 그 아래 위 8비트 눌림(0x0A)·뗌(0x0B), 맨 아래 비트 반복.
    private func data1(key: Int, state: Int, isRepeat: Bool = false) -> Int {
        (key << 16) | (state << 8) | (isRepeat ? 1 : 0)
    }

    private func decode(_ data: Int, subtype: Int = 8, flags: UInt64 = 0) -> RampKeyEvent? {
        RampKeyDecoder.decode(subtype: subtype, data1: data, eventFlags: flags)
    }

    @Test("올림·내림 눌림")
    func press() {
        #expect(decode(data1(key: 2, state: 0x0A)) == RampKeyEvent(key: .up, state: .down, isRepeat: false, modifiers: .init()))
        #expect(decode(data1(key: 3, state: 0x0A)) == RampKeyEvent(key: .down, state: .down, isRepeat: false, modifiers: .init()))
    }

    @Test("뗌")
    func release() {
        #expect(decode(data1(key: 2, state: 0x0B))?.state == .up)
        #expect(decode(data1(key: 3, state: 0x0B))?.key == .down)
    }

    @Test("반복 비트")
    func repeatBit() {
        #expect(decode(data1(key: 2, state: 0x0A, isRepeat: true))?.isRepeat == true)
        #expect(decode(data1(key: 2, state: 0x0A, isRepeat: false))?.isRepeat == false)
    }

    @Test("Option·Shift 표시: 없음, Option, Shift, 둘 다")
    func modifiers() {
        let option = CGEventFlags.maskAlternate.rawValue
        let shift = CGEventFlags.maskShift.rawValue
        let data = data1(key: 2, state: 0x0A)
        #expect(decode(data)?.modifiers.label == "")
        #expect(decode(data, flags: option)?.modifiers.label == "opt")
        #expect(decode(data, flags: shift)?.modifiers.label == "shift")
        #expect(decode(data, flags: option | shift)?.modifiers.label == "opt+shift")
    }

    @Test("다른 수식키(Command, Control)는 남기지 않는다")
    func ignoresOtherModifiers() {
        let others = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskControl.rawValue | CGEventFlags.maskSecondaryFn.rawValue
        #expect(decode(data1(key: 2, state: 0x0A), flags: others)?.modifiers == RampKeyModifiers())
    }

    @Test("밝기 키가 아니면 버린다 (소리 키 0, 키보드 조명 21)", arguments: [0, 1, 4, 21, 0xFFFF])
    func dropsOtherKeys(key: Int) {
        #expect(decode(data1(key: key, state: 0x0A)) == nil)
    }

    @Test("눌림·뗌이 아닌 상태는 버린다", arguments: [0x00, 0x09, 0x0C, 0xFF])
    func dropsOtherStates(state: Int) {
        #expect(decode(data1(key: 2, state: state)) == nil)
    }

    @Test("서브타입이 8이 아니면 버린다", arguments: [0, 7, 9])
    func dropsOtherSubtypes(subtype: Int) {
        #expect(decode(data1(key: 2, state: 0x0A), subtype: subtype) == nil)
    }
}
