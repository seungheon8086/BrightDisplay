import CoreGraphics
import Foundation
import Testing
@testable import SystemBridge

// 디스플레이 프리셋 읽기·바꾸기 (#104). 위쪽은 비공개 호출 없이 순수한 부분을, 가운데는 가짜 호출로 순서를,
// 아래쪽(실제 Mac)은 읽기만 한다. setter를 실제로 부르는 테스트는 없다(화면이 바뀐다).

private let xdrHex = "58627742a50b43f0bfbab725628fcbc7"
private let p3Hex = "b090775a2e2444dbb1eee57bfcb0b57a"

private func presetID(_ hex: String) -> DisplayPresetID {
    DisplayPresetID(hex: hex)!
}

// MARK: - DisplayPresetID

@Suite("DisplayPresetID")
struct DisplayPresetIDTests {
    @Test("소문자 16진수 32글자는 받는다")
    func valid() {
        #expect(DisplayPresetID(hex: xdrHex) != nil)
        #expect(DisplayPresetID(hex: String(repeating: "0", count: 32)) != nil)
        #expect(DisplayPresetID(hex: "0123456789abcdef0123456789abcdef") != nil)
    }

    @Test("거절: 대문자, 31·33글자, 16진수 아님, 빈 글자, 공백·줄바꿈이 붙음, ASCII가 아닌 숫자")
    func rejected() {
        #expect(DisplayPresetID(hex: xdrHex.uppercased()) == nil)
        #expect(DisplayPresetID(hex: String(xdrHex.dropLast())) == nil)
        #expect(DisplayPresetID(hex: xdrHex + "0") == nil)
        #expect(DisplayPresetID(hex: String(repeating: "g", count: 32)) == nil)
        #expect(DisplayPresetID(hex: "") == nil)
        #expect(DisplayPresetID(hex: xdrHex + "\n") == nil)
        #expect(DisplayPresetID(hex: String(xdrHex.dropLast(2)) + " 0") == nil)
        // 전각 숫자 32글자: `count`는 32지만 ASCII가 아니다.
        #expect(DisplayPresetID(hex: String(repeating: "０", count: 32)) == nil)
    }

    @Test("description은 소문자 16진수이고, 다시 hex로 만들면 같다")
    func roundTrip() {
        let id = presetID(xdrHex)
        #expect(id.description == xdrHex)
        #expect("\(id)" == xdrHex)
        #expect(DisplayPresetID(hex: id.description) == id)
        #expect(presetID(xdrHex) != presetID(p3Hex))
    }

    @Test("16바이트 데이터 → 소문자 16진수. 길이가 16이 아니면 nil")
    func fromData() {
        let bytes = Data([0x58, 0x62, 0x77, 0x42, 0xa5, 0x0b, 0x43, 0xf0, 0xbf, 0xba, 0xb7, 0x25, 0x62, 0x8f, 0xcb, 0xc7])
        #expect(DisplayPresetID(data: bytes)?.description == xdrHex)
        #expect(DisplayPresetID(data: Data(repeating: 0x0a, count: 16))?.description == String(repeating: "0a", count: 16))
        #expect(DisplayPresetID(data: Data(count: 15)) == nil)
        #expect(DisplayPresetID(data: Data(count: 17)) == nil)
        #expect(DisplayPresetID(data: Data()) == nil)
    }
}

// MARK: - 사전 → 칸

@Suite("프리셋 사전 → 칸")
struct PresetSlotTests {
    private static let idBytes = Data(repeating: 0xab, count: 16)
    private static let idHex = String(repeating: "ab", count: 16)

    private func dictionary(_ entries: [String: Any]) -> CFDictionary {
        entries as CFDictionary
    }

    @Test("유효한 칸 (ID가 16바이트 데이터)")
    func validWithDataID() {
        let slot = PresetSlot.parse(index: 3, dictionary: dictionary([
            "PresetValid": true, "PresetName": "XDR", "PresetUniqueID": Self.idBytes,
        ]))
        #expect(slot == .valid(DisplayPreset(index: 3, id: presetID(Self.idHex), name: "XDR")))
    }

    @Test("유효한 칸 (ID가 소문자 16진수 문자열)")
    func validWithStringID() {
        let slot = PresetSlot.parse(index: 0, dictionary: dictionary([
            "PresetValid": true, "PresetName": "P3", "PresetUniqueID": p3Hex,
        ]))
        #expect(slot == .valid(DisplayPreset(index: 0, id: presetID(p3Hex), name: "P3")))
    }

    @Test("PresetValid가 false면 빈 칸이고, 다른 키가 없어도 된다")
    func invalid() {
        #expect(PresetSlot.parse(index: 7, dictionary: dictionary(["PresetValid": false])) == .invalid(index: 7))
    }

    @Test("PresetValid가 0·1 숫자여도 받는다")
    func validAsNumber() {
        #expect(PresetSlot.parse(index: 1, dictionary: dictionary(["PresetValid": 0])) == .invalid(index: 1))
        let slot = PresetSlot.parse(index: 1, dictionary: dictionary([
            "PresetValid": 1, "PresetName": "n", "PresetUniqueID": Self.idBytes,
        ]))
        #expect(slot == .valid(DisplayPreset(index: 1, id: presetID(Self.idHex), name: "n")))
    }

    @Test("사전이 없으면 읽지 못한 칸")
    func missingDictionary() {
        #expect(isUnreadable(PresetSlot.parse(index: 4, dictionary: nil), index: 4))
    }

    /// 읽혀서는 안 되는 사전들. (`@Test` 인자는 Sendable이어야 해서 번호로 고른다.)
    static var unreadableCases: [(why: String, entries: [String: Any])] { [
        ("PresetValid 없음", [:]),
        ("PresetValid가 불이 아님", ["PresetValid": "yes"]),
        ("PresetValid가 0·1이 아닌 숫자", ["PresetValid": 2]),
        ("이름 없음", ["PresetValid": true, "PresetUniqueID": idBytes]),
        ("이름이 문자열이 아님", ["PresetValid": true, "PresetName": 42, "PresetUniqueID": idBytes]),
        ("ID 없음", ["PresetValid": true, "PresetName": "n"]),
        ("ID가 빈 문자열", ["PresetValid": true, "PresetName": "n", "PresetUniqueID": ""]),
        ("ID가 빈 데이터", ["PresetValid": true, "PresetName": "n", "PresetUniqueID": Data()]),
        ("ID 데이터가 16바이트가 아님", ["PresetValid": true, "PresetName": "n", "PresetUniqueID": Data(count: 8)]),
        ("ID 문자열이 대문자", ["PresetValid": true, "PresetName": "n", "PresetUniqueID": idHex.uppercased()]),
        ("ID 문자열이 짧음", ["PresetValid": true, "PresetName": "n", "PresetUniqueID": "abc-123"]),
        ("ID가 숫자", ["PresetValid": true, "PresetName": "n", "PresetUniqueID": 7]),
    ] }

    @Test("빠진 키와 형이 다른 값은 읽지 못한 칸이다", arguments: PresetSlotTests.unreadableCases.indices)
    func unreadable(caseIndex: Int) {
        let testCase = Self.unreadableCases[caseIndex]
        let slot = PresetSlot.parse(index: 9, dictionary: dictionary(testCase.entries))
        #expect(isUnreadable(slot, index: 9), "\(testCase.why): \(slot)")
    }

    private func isUnreadable(_ slot: PresetSlot, index expected: Int) -> Bool {
        if case .unreadable(let index, _) = slot { index == expected } else { false }
    }
}

// MARK: - 훑기와 고르기

@Suite("프리셋 훑기·ID 고르기")
struct PresetSelectionTests {
    private let first = DisplayPreset(index: 0, id: presetID(xdrHex), name: "XDR")
    private let second = DisplayPreset(index: 1, id: presetID(p3Hex), name: "P3")

    @Test("훑기: 유효한 칸만 남기고, 읽지 못한 칸만 센다(빈 칸은 세지 않는다)")
    func scan() {
        let scan = PresetScan(slots: [
            .valid(first), .invalid(index: 1), .unreadable(index: 2, reason: "x"), .valid(second), .unreadable(index: 4, reason: "y"),
        ])
        #expect(scan.presets == [first, second])
        #expect(scan.skippedSlotCount == 2)
    }

    @Test("0개: 없음")
    func none() {
        #expect(PresetSelection.select(id: presetID(String(repeating: "1", count: 32)), in: [first, second]) == .notFound)
        #expect(PresetSelection.select(id: first.id, in: []) == .notFound)
    }

    @Test("1개: 그 칸")
    func one() {
        #expect(PresetSelection.select(id: second.id, in: [first, second]) == .found(second))
    }

    @Test("2개: 모호함")
    func several() {
        let duplicate = DisplayPreset(index: 5, id: first.id, name: "XDR 복사본")
        #expect(PresetSelection.select(id: first.id, in: [first, second, duplicate]) == .ambiguous([first, duplicate]))
    }
}

// MARK: - CoreDisplayPresetAccess (가짜 호출)

/// 가짜 CoreDisplay. 칸을 사전으로 들고, setter가 몇 번 불렸는지 센다.
@MainActor
private final class FakeCoreDisplay {
    var slots: [CFDictionary?]
    var active: Int
    var setterExists = true
    var setterResult = true
    private(set) var setCalls: [Int] = []
    var declaredSlotCount: Int?

    init(slots: [CFDictionary?], active: Int = 0) {
        self.slots = slots
        self.active = active
    }

    var calls: CoreDisplayPresetAccess.Calls {
        CoreDisplayPresetAccess.Calls(
            slotCount: { self.declaredSlotCount ?? self.slots.count },
            activeIndex: { self.active },
            copySlot: { $0 < self.slots.count ? self.slots[$0] : nil },
            setActiveIndex: setterExists ? { index in
                self.setCalls.append(index)
                return self.setterResult
            } : nil
        )
    }

    static func slot(hex: String, name: String) -> CFDictionary {
        ["PresetValid": true, "PresetName": name, "PresetUniqueID": Data(hex: hex)] as CFDictionary
    }

    static let emptySlot = ["PresetValid": false] as CFDictionary
    static let brokenSlot = ["PresetValid": true] as CFDictionary
}

private extension Data {
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        self.init(bytes)
    }
}

@Suite("CoreDisplayPresetAccess: 가짜 호출")
@MainActor
struct CoreDisplayPresetAccessFakeTests {
    private func makeFake(active: Int = 1) -> FakeCoreDisplay {
        FakeCoreDisplay(slots: [
            FakeCoreDisplay.slot(hex: xdrHex, name: "Apple XDR Display (P3-1600 nits)"),
            FakeCoreDisplay.slot(hex: p3Hex, name: "Apple Display (P3-500 nits)"),
            FakeCoreDisplay.emptySlot,
            FakeCoreDisplay.brokenSlot,
        ], active: active)
    }

    @Test("presets: 유효한 칸만 칸 순서로, 읽지 못한 칸 수는 skippedSlotCount")
    func presets() throws {
        let access = CoreDisplayPresetAccess(calls: makeFake().calls)
        #expect(access.skippedSlotCount == 0)
        let presets = try access.presets()
        #expect(presets.map(\.index) == [0, 1])
        #expect(presets.map(\.id) == [presetID(xdrHex), presetID(p3Hex)])
        #expect(presets.map(\.name) == ["Apple XDR Display (P3-1600 nits)", "Apple Display (P3-500 nits)"])
        #expect(access.skippedSlotCount == 1)   // brokenSlot만. emptySlot은 빈 칸이다.
    }

    @Test("presets: 칸 수가 상한(4096)이면 읽고, 넘으면 사전을 읽지 않고 tooManySlots")
    func slotCountLimit() throws {
        let fake = FakeCoreDisplay(slots: [])
        var copied = 0
        var calls = fake.calls
        calls.slotCount = { 4096 }
        calls.copySlot = { _ in
            copied += 1
            return nil
        }
        #expect(try CoreDisplayPresetAccess(calls: calls).presets().isEmpty)
        #expect(copied == 4096)

        copied = 0
        calls.slotCount = { 4097 }
        let access = CoreDisplayPresetAccess(calls: calls)
        #expect(throws: DisplayPresetError.tooManySlots(4097)) { try access.presets() }
        #expect(copied == 0)
    }

    @Test("activePresetID: 지금 칸의 ID")
    func active() throws {
        #expect(try CoreDisplayPresetAccess(calls: makeFake(active: 1).calls).activePresetID() == presetID(p3Hex))
        #expect(try CoreDisplayPresetAccess(calls: makeFake(active: 0).calls).activePresetID() == presetID(xdrHex))
    }

    @Test("activePresetID: 음수, 범위 밖, 빈 칸, 읽지 못한 칸은 nil")
    func activeNil() throws {
        for index in [-1, 4, 2, 3] {
            #expect(try CoreDisplayPresetAccess(calls: makeFake(active: index).calls).activePresetID() == nil, "번호 \(index)")
        }
    }

    @Test("select: 한 칸에 맞으면 setter를 한 번, 그 칸 번호로 부르고 반환값을 그대로 돌려준다")
    func selectCallsSetterOnce() throws {
        let fake = makeFake(active: 0)
        let access = CoreDisplayPresetAccess(calls: fake.calls)
        #expect(try access.select(presetID(p3Hex)) == true)
        #expect(fake.setCalls == [1])

        fake.setterResult = false
        #expect(try access.select(presetID(xdrHex)) == false)
        #expect(fake.setCalls == [1, 0])
    }

    @Test("select: 이미 그 프리셋이어도 setter를 부른다")
    func selectWhenAlreadyActive() throws {
        let fake = makeFake(active: 1)
        _ = try CoreDisplayPresetAccess(calls: fake.calls).select(presetID(p3Hex))
        #expect(fake.setCalls == [1])
    }

    @Test("select: 맞는 칸이 없으면 부르지 않고 notFound")
    func selectNotFound() {
        let fake = makeFake()
        let access = CoreDisplayPresetAccess(calls: fake.calls)
        let id = presetID(String(repeating: "1", count: 32))
        #expect(throws: DisplayPresetError.notFound(id)) { try access.select(id) }
        #expect(fake.setCalls.isEmpty)
    }

    @Test("select: 같은 ID가 여러 칸이면 부르지 않고 ambiguous")
    func selectAmbiguous() {
        let fake = makeFake()
        fake.slots.append(FakeCoreDisplay.slot(hex: xdrHex, name: "XDR 복사본"))
        let access = CoreDisplayPresetAccess(calls: fake.calls)
        #expect(throws: DisplayPresetError.ambiguous(presetID(xdrHex))) { try access.select(presetID(xdrHex)) }
        #expect(fake.setCalls.isEmpty)
    }

    @Test("select: setter가 없으면 symbolMissing. 읽기는 된다")
    func selectWithoutSetter() throws {
        let fake = makeFake()
        fake.setterExists = false
        let access = CoreDisplayPresetAccess(calls: fake.calls)
        #expect(throws: DisplayPresetError.symbolMissing(CoreDisplayPresetAccess.setSymbol)) { try access.select(presetID(xdrHex)) }
        #expect(try access.presets().count == 2)
        #expect(try access.activePresetID() == presetID(p3Hex))
    }

    @Test("select: 칸 수가 상한을 넘으면 tooManySlots이고 부르지 않는다")
    func selectTooManySlots() {
        let fake = makeFake()
        fake.declaredSlotCount = 5000
        let access = CoreDisplayPresetAccess(calls: fake.calls)
        #expect(throws: DisplayPresetError.tooManySlots(5000)) { try access.select(presetID(xdrHex)) }
        #expect(fake.setCalls.isEmpty)
    }

    @Test("함수 이름 다섯 개는 알려진 값과 같다")
    func symbolNames() {
        #expect(CoreDisplayPresetAccess.countSymbol == "CoreDisplay_Display_GetPresetCount")
        #expect(CoreDisplayPresetAccess.activeIndexSymbol == "CoreDisplay_Display_GetActivePresetIndex")
        #expect(CoreDisplayPresetAccess.copySymbol == "CoreDisplay_Display_CopyPreset")
        #expect(CoreDisplayPresetAccess.setSymbol == "CoreDisplay_Display_SetActivePresetIndex")
        #expect(CoreDisplayPresetAccess.factoryDefaultSymbol == "CoreDisplay_Display_GetFactoryDefaultPresetIndex")
    }
}

// MARK: - 실제 Mac (읽기만)

/// 이 Mac에서 프리셋을 읽는다. `select`는 부르지 않는다(화면이 바뀐다).
/// macOS 업데이트 뒤에 여기서 실패하면 앱 고장이 아니라 NFR-5 점검 신호다(docs/os-update-check.md).
@Suite("프리셋: 이 Mac (읽기만)")
@MainActor
struct CoreDisplayPresetAccessLiveTests {
    @Test("내장 디스플레이에서 init이 되고, 프리셋 목록과 지금 프리셋이 읽힌다", .enabled(if: builtInDisplayID() != nil))
    func readsPresets() throws {
        let display = try #require(builtInDisplayID())
        let access = try CoreDisplayPresetAccess(display: display)
        let presets = try access.presets()
        #expect(!presets.isEmpty, "유효한 프리셋이 하나도 없음 (읽지 못한 칸 \(access.skippedSlotCount))")
        #expect(Set(presets.map(\.id)).count == presets.count, "같은 ID가 여러 칸에 있음")
        if let active = try access.activePresetID() {
            #expect(presets.contains { $0.id == active }, "지금 프리셋 \(active)이 목록에 없음")
        }
    }
}
