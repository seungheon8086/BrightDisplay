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

    @Test("함수 이름 네 개는 알려진 값과 같다")
    func symbolNames() {
        #expect(CoreDisplayPresetAccess.countSymbol == "CoreDisplay_Display_GetPresetCount")
        #expect(CoreDisplayPresetAccess.activeIndexSymbol == "CoreDisplay_Display_GetActivePresetIndex")
        #expect(CoreDisplayPresetAccess.copySymbol == "CoreDisplay_Display_CopyPreset")
        #expect(CoreDisplayPresetAccess.setSymbol == "CoreDisplay_Display_SetActivePresetIndex")
    }
}

// MARK: - 프리셋 키 (HDR·SDR 최대, 색 키)

/// 이 Mac(MacBookPro18,1, macOS 27.2.1)의 유효 프리셋 11개를 `probe preset list --keys`로 읽은 값대로 흉내 낸 것.
/// 색 키 아닌 키(설명, 지연 모드 등)는 뺐다. 값은 모두 CFNumber다.
private struct FakePreset {
    var name: String
    var hex: String
    var colorSpace = 0
    var calibrationSpace = 0
    var whitePoint = 3
    var whiteX = 0.3127
    var whiteY = 0.329
    var transfer = 0
    var gtfGamma: Double? = 2.2
    var gammaAd = 2.2
    var purePowerGamma: Double? = 2.2
    var slider = 500.0
    var maxSDR = 500.0
    var maxHDR = 500.0

    var entries: [String: Any] {
        var result: [String: Any] = [
            "PresetValid": true, "PresetName": name, "PresetUniqueID": Data(hex: hex),
            "PresetColorSpace": colorSpace, "PresetCalibrationSpace": calibrationSpace,
            "PresetWhitePoint": whitePoint, "PresetCustomWhitePointX": whiteX, "PresetCustomWhitePointY": whiteY,
            "PresetDefaultTransferFunction": transfer, "PresetGammaAd": gammaAd,
            "PresetHostMaxSliderBrightness": slider, "PresetMaxSDRLuminance": maxSDR, "PresetMaxHDRLuminance": maxHDR,
        ]
        if let gtfGamma { result["PresetGTFgamma"] = gtfGamma }
        if let purePowerGamma { result["PresetPurePowerGamma"] = purePowerGamma }
        return result
    }

    /// 칸을 읽은 결과(유효해야 한다)
    func preset(index: Int) -> DisplayPreset {
        guard case .valid(let preset) = PresetSlot.parse(index: index, dictionary: entries as CFDictionary) else {
            fatalError("유효한 칸이어야 함: \(name)")
        }
        return preset
    }
}

/// 이 Mac의 유효 프리셋 11개. [0]이 Apple XDR Display, [1]이 Apple Display(P3-500)다.
private func thisMacPresets() -> [FakePreset] {
    [
        FakePreset(name: "Apple XDR Display (P3-1600 nits)", hex: xdrHex, maxHDR: 1600),
        FakePreset(name: "Apple Display (P3-500 nits)", hex: p3Hex),
        FakePreset(name: "HDR Video (P3-ST 2084)", hex: "e60ff3388d384092bed7a0b41d8aa6d3", slider: 100, maxSDR: 100, maxHDR: 1000),
        FakePreset(name: "HDTV Video (BT.709-BT.1886)", hex: "d10dd1f644374ba1910be3c666ad34ef", colorSpace: 1, transfer: 1,
                   gtfGamma: nil, gammaAd: 2.4, purePowerGamma: nil, slider: 100, maxSDR: 100, maxHDR: 100),
        FakePreset(name: "NTSC Video (BT.601 SMPTE-C)", hex: "8d4fd425d5ec4a7b9cd9ce4842dc791c", colorSpace: 3, transfer: 1,
                   gtfGamma: nil, gammaAd: 2.4, purePowerGamma: nil, slider: 100, maxSDR: 100, maxHDR: 100),
        FakePreset(name: "PAL & SECAM Video (BT.601 EBU)", hex: "a3d4068ca2834c038f2f331f2d935364", colorSpace: 4, transfer: 1,
                   gtfGamma: nil, gammaAd: 2.4, purePowerGamma: nil, slider: 100, maxSDR: 100, maxHDR: 100),
        FakePreset(name: "Digital Cinema (P3-DCI)", hex: "db9b306874ed4a81a6504701554c9f9b", whitePoint: 4, whiteX: 0.314, whiteY: 0.351,
                   gtfGamma: 2.6, gammaAd: 2.6, purePowerGamma: 2.6, slider: 48, maxSDR: 48, maxHDR: 48),
        FakePreset(name: "Digital Cinema (P3-D65)", hex: "59ebc79770834900bb6668acde806bcc",
                   gtfGamma: 2.6, gammaAd: 2.6, purePowerGamma: 2.6, slider: 48, maxSDR: 48, maxHDR: 48),
        FakePreset(name: "Design & Print (P3-D50)", hex: "c2156552c77b4b298eb29623004d385a", whitePoint: 1, whiteX: 0.34567, whiteY: 0.3585,
                   slider: 160, maxSDR: 160, maxHDR: 160),
        FakePreset(name: "Photography (P3-D65)", hex: "3feb73e9be134a649e2ba519b36c56e0", slider: 160, maxSDR: 160, maxHDR: 160),
        FakePreset(name: "Internet & Web (sRGB)", hex: "5753ced21e194de6a53901eb59550fc9", colorSpace: 2, transfer: 2,
                   gtfGamma: nil, purePowerGamma: nil, slider: 80, maxSDR: 80, maxHDR: 80),
    ]
}

private func parsed(_ fakes: [FakePreset]) -> [DisplayPreset] {
    fakes.enumerated().map { $0.element.preset(index: $0.offset) }
}

/// 다른 기종을 흉내 낸 목록: ID를 모두 새 값으로 바꾼다(같은 순서, 같은 키).
private func renumbered(_ fakes: [FakePreset]) -> [FakePreset] {
    fakes.enumerated().map { offset, fake in
        var copy = fake
        copy.hex = String(format: "%02x", 0xa0 + offset) + String(repeating: "7", count: 30)
        return copy
    }
}

@Suite("프리셋 키 읽기: HDR·SDR 최대, 색 키")
struct PresetKeyReadingTests {
    private func parse(_ entries: [String: Any]) -> DisplayPreset? {
        if case .valid(let preset) = PresetSlot.parse(index: 0, dictionary: entries as CFDictionary) { preset } else { nil }
    }

    private var base: [String: Any] {
        ["PresetValid": true, "PresetName": "n", "PresetUniqueID": Data(count: 16)]
    }

    @Test("이 Mac의 XDR 칸: SDR 500, HDR 1600, 색 키 필수 8개와 선택 3개가 모두 있다")
    func xdrSlot() throws {
        let preset = try #require(parse(thisMacPresets()[0].entries))
        #expect(preset.maxSDRNits == 500)
        #expect(preset.maxHDRNits == 1600)
        #expect(Set(preset.colorKeys.keys) == Set(PresetSlot.colorKeyNames))
        #expect(preset.colorKeys["PresetCustomWhitePointX"] == "0.312700")
        #expect(preset.colorKeys["PresetMaxSDRLuminance"] == "500.000000")
    }

    @Test("키가 없으면 칸은 유효하고 값은 nil, 색 키는 빈 사전")
    func missingKeys() throws {
        let preset = try #require(parse(base))
        #expect(preset.maxSDRNits == nil)
        #expect(preset.maxHDRNits == nil)
        #expect(preset.colorKeys.isEmpty)
    }

    @Test("형이 다르면(문자열, 불, 데이터) 칸은 유효하고 값은 nil")
    func wrongTypes() throws {
        for wrong: Any in ["500", true, Data(count: 4)] {
            var entries = thisMacPresets()[0].entries
            entries["PresetMaxSDRLuminance"] = wrong
            entries["PresetMaxHDRLuminance"] = wrong
            let preset = try #require(parse(entries), "\(wrong)")
            #expect(preset.maxSDRNits == nil, "\(wrong)")
            #expect(preset.maxHDRNits == nil, "\(wrong)")
            #expect(preset.colorKeys.isEmpty, "SDR 최대가 색 키에도 들어 있다: \(wrong)")
        }
    }

    @Test("필수 색 키가 하나라도 없으면 색 키 전체가 빈 사전. 선택 키가 없는 것은 괜찮다")
    func requiredColorKey() throws {
        for key in PresetSlot.requiredColorKeys {
            var entries = thisMacPresets()[0].entries
            entries[key] = nil
            #expect(try #require(parse(entries)).colorKeys.isEmpty, "\(key) 없음")
        }
        for key in PresetSlot.optionalColorKeys {
            var entries = thisMacPresets()[0].entries
            entries[key] = nil
            let preset = try #require(parse(entries))
            #expect(!preset.colorKeys.isEmpty, "\(key) 없음")
            #expect(preset.colorKeys[key] == nil)
        }
    }

    @Test("색 키 값이 숫자가 아니거나 NaN·무한대면 빈 사전. 칸은 유효하다")
    func badColorValue() throws {
        for key in PresetSlot.colorKeyNames {
            for wrong: Any in ["2.2", true, Double.nan, Double.infinity] {
                var entries = thisMacPresets()[0].entries
                entries[key] = wrong
                let preset = try #require(parse(entries), "\(key) = \(wrong)")
                #expect(preset.colorKeys.isEmpty, "\(key) = \(wrong)")
            }
        }
    }

    @Test("반올림: 소수 6자리. 부동소수 잡음은 같고 진짜 차이는 다르다")
    func rounding() throws {
        var a = thisMacPresets()[0].entries
        var b = a
        a["PresetCustomWhitePointX"] = 0.3127
        b["PresetCustomWhitePointX"] = 0.3127 + 1e-12
        #expect(try #require(parse(a)).colorKeys == (try #require(parse(b)).colorKeys))
        b["PresetCustomWhitePointX"] = 0.3128
        #expect(try #require(parse(a)).colorKeys != (try #require(parse(b)).colorKeys))
    }

    @Test("정수·실수 CFNumber 모두 읽는다")
    func integerNumber() throws {
        var entries = thisMacPresets()[0].entries
        entries["PresetMaxSDRLuminance"] = 500 as Int
        entries["PresetMaxHDRLuminance"] = 1600.5 as Double
        let preset = try #require(parse(entries))
        #expect(preset.maxSDRNits == 500)
        #expect(preset.maxHDRNits == 1600.5)
    }
}

@Suite("PresetPairing: XDR·SDR 짝 찾기")
struct PresetPairingTests {
    @Test("이 Mac의 11개: 짝 = Apple XDR Display(P3-1600)와 Apple Display(P3-500)")
    func thisMac() throws {
        let pair = try #require(PresetPairing.find(in: parsed(thisMacPresets())))
        #expect(pair.xdr.name == "Apple XDR Display (P3-1600 nits)")
        #expect(pair.xdr.id == presetID(xdrHex))
        #expect(pair.sdr.name == "Apple Display (P3-500 nits)")
        #expect(pair.sdr.id == presetID(p3Hex))
    }

    @Test("목록 순서가 달라도 같은 짝")
    func order() throws {
        let pair = try #require(PresetPairing.find(in: parsed(thisMacPresets().reversed())))
        #expect(pair.xdr.id == presetID(xdrHex))
        #expect(pair.sdr.id == presetID(p3Hex))
    }

    @Test("ID를 모두 새 값으로 바꿔도 짝을 찾는다(다른 기종 흉내)")
    func otherIDs() throws {
        let fakes = renumbered(thisMacPresets())
        let pair = try #require(PresetPairing.find(in: parsed(fakes)))
        #expect(pair.xdr.id == presetID(fakes[0].hex))
        #expect(pair.sdr.id == presetID(fakes[1].hex))
        #expect(pair.xdr.id != presetID(xdrHex))
    }

    @Test("이름을 바꿔도(지역화, 사용자 변경) 짝을 찾는다")
    func otherNames() throws {
        var fakes = thisMacPresets()
        fakes[0].name = "Apple XDR 디스플레이"
        fakes[1].name = "내 프리셋"
        let pair = try #require(PresetPairing.find(in: parsed(fakes)))
        #expect(pair.xdr.id == presetID(xdrHex))
        #expect(pair.sdr.id == presetID(p3Hex))
    }

    @Test("HDR Video(P3-ST 2084)처럼 HDR 최대가 높아도 짝이 없으면 걸러진다")
    func hdrVideoAlone() {
        let fakes = thisMacPresets().filter { !$0.name.hasPrefix("Apple") }
        #expect(PresetPairing.find(in: parsed(fakes)) == nil)
    }

    @Test("짝 후보가 둘이면 nil (SDR 쪽 복사본)")
    func twoSDRCandidates() {
        var fakes = thisMacPresets()
        var copy = fakes[1]
        copy.name = "내 P3-500"
        copy.hex = "11111111111111111111111111111111"
        fakes.append(copy)
        #expect(PresetPairing.find(in: parsed(fakes)) == nil)
    }

    @Test("짝 후보가 둘이면 nil (XDR 쪽 복사본)")
    func twoXDRCandidates() {
        var fakes = thisMacPresets()
        var copy = fakes[0]
        copy.hex = "22222222222222222222222222222222"
        fakes.append(copy)
        #expect(PresetPairing.find(in: parsed(fakes)) == nil)
    }

    @Test("찾은 X·S의 ID가 다른 칸에도 있으면 nil(select가 어느 칸인지 모른다)")
    func duplicateID() {
        for index in [0, 1] {
            var fakes = thisMacPresets()
            var copy = fakes[index]
            copy.colorSpace = 2  // 색 키가 달라 짝 후보는 늘지 않지만 같은 ID가 두 칸이다.
            fakes.append(copy)
            #expect(PresetPairing.find(in: parsed(fakes)) == nil, "복사본이 \(index == 0 ? "XDR" : "SDR")")
        }
    }

    @Test("짝이 0개: 빈 목록, XDR만, SDR만")
    func zero() {
        let fakes = thisMacPresets()
        #expect(PresetPairing.find(in: []) == nil)
        #expect(PresetPairing.find(in: parsed([fakes[0]])) == nil)
        #expect(PresetPairing.find(in: parsed([fakes[1]])) == nil)
    }

    @Test("SDR 쪽 색 키가 하나라도 다르면 nil")
    func oneColorKeyDiffers() {
        let changes: [(String, (inout FakePreset) -> Void)] = [
            ("백색점", { $0.whitePoint = 1 }), ("백색점 x", { $0.whiteX = 0.3128 }), ("백색점 y", { $0.whiteY = 0.33 }),
            ("감마", { $0.gammaAd = 2.4 }), ("색 공간", { $0.colorSpace = 2 }), ("보정 공간", { $0.calibrationSpace = 1 }),
            ("전달 함수", { $0.transfer = 1 }), ("GTF 감마", { $0.gtfGamma = 2.6 }), ("GTF 감마 없음", { $0.gtfGamma = nil }),
            ("순수 거듭제곱 감마", { $0.purePowerGamma = 2.6 }), ("슬라이더 최대", { $0.slider = 160 }),
        ]
        for (label, change) in changes {
            var fakes = Array(thisMacPresets().prefix(2))
            change(&fakes[1])
            #expect(PresetPairing.find(in: parsed(fakes)) == nil, "\(label)")
        }
        // SDR 최대만 다르고 HDR 최대는 같은 경우: 색 키(SDR 최대)가 달라서 짝이 아니다.
        var fakes = Array(thisMacPresets().prefix(2))
        fakes[1].maxSDR = 400
        fakes[1].maxHDR = 400
        #expect(PresetPairing.find(in: parsed(fakes)) == nil, "SDR 최대")
    }

    @Test("SDR 쪽 HDR 최대가 SDR 최대와 다르면 nil")
    func sdrSideHasHeadroom() {
        var fakes = Array(thisMacPresets().prefix(2))
        fakes[1].maxHDR = 600
        #expect(PresetPairing.find(in: parsed(fakes)) == nil)
    }

    @Test("XDR 쪽 HDR 최대: 1000이면 후보, 999.9면 후보가 아니다")
    func xdrThreshold() {
        var fakes = Array(thisMacPresets().prefix(2))
        fakes[0].maxHDR = 1000
        #expect(PresetPairing.find(in: parsed(fakes)) != nil)
        fakes[0].maxHDR = 999.9
        #expect(PresetPairing.find(in: parsed(fakes)) == nil)
        #expect(PresetPairing.xdrMinimumHDRNits == 1000)
    }

    @Test("colorKeys가 비어 있으면 짝이 아니다(둘 다 비어 있어도)")
    func emptyColorKeys() {
        let kept = parsed(Array(thisMacPresets().prefix(2)))
        let stripped = kept.map {
            DisplayPreset(index: $0.index, id: $0.id, name: $0.name, maxSDRNits: $0.maxSDRNits, maxHDRNits: $0.maxHDRNits, colorKeys: [:])
        }
        #expect(PresetPairing.find(in: stripped) == nil)
        #expect(PresetPairing.find(in: [kept[0], stripped[1]]) == nil)
        #expect(PresetPairing.find(in: [stripped[0], kept[1]]) == nil)
    }

    @Test("HDR·SDR 최대가 없으면(nil) 짝이 아니다")
    func missingNits() {
        let kept = parsed(Array(thisMacPresets().prefix(2)))
        func with(_ preset: DisplayPreset, sdr: Double?, hdr: Double?) -> DisplayPreset {
            DisplayPreset(index: preset.index, id: preset.id, name: preset.name, maxSDRNits: sdr, maxHDRNits: hdr, colorKeys: preset.colorKeys)
        }
        #expect(PresetPairing.find(in: [with(kept[0], sdr: 500, hdr: nil), kept[1]]) == nil)
        #expect(PresetPairing.find(in: [kept[0], with(kept[1], sdr: nil, hdr: 500)]) == nil)
        #expect(PresetPairing.find(in: [kept[0], with(kept[1], sdr: 500, hdr: nil)]) == nil)
        #expect(PresetPairing.find(in: [with(kept[0], sdr: 500, hdr: .nan), kept[1]]) == nil)
    }
}

@Suite("NativeMaxDecision: N100 판정")
struct NativeMaxDecisionTests {
    /// SDR 최대가 `sdr`인 XDR 프리셋을 가진 짝
    private func pair(sdr: Double?) -> PresetPair {
        var xdr = thisMacPresets()[0].preset(index: 0)
        xdr = DisplayPreset(index: 0, id: xdr.id, name: xdr.name, maxSDRNits: sdr, maxHDRNits: xdr.maxHDRNits, colorKeys: xdr.colorKeys)
        return PresetPair(xdr: xdr, sdr: thisMacPresets()[1].preset(index: 1))
    }

    @Test("0 초과 1000 미만이면 preset: 500, 600, 999.9, 0.1")
    func preset() {
        for nits in [500.0, 600, 999.9, 0.1] {
            #expect(NativeMaxDecision.decide(pair: pair(sdr: nits)) == .preset(nits), "\(nits)")
        }
    }

    @Test("1000 이상이면 noBoostRange: 1000, 1600")
    func noBoostRange() {
        #expect(NativeMaxDecision.decide(pair: pair(sdr: 1000)) == .noBoostRange(1000))
        #expect(NativeMaxDecision.decide(pair: pair(sdr: 1600)) == .noBoostRange(1600))
    }

    @Test("값이 없거나 쓸 수 없으면 fallback: nil, 0, 음수, NaN, 무한대")
    func fallback() {
        for nits in [nil, 0, -500, .nan, .infinity, -.infinity] as [Double?] {
            #expect(NativeMaxDecision.decide(pair: pair(sdr: nits)) == .fallback, "\(String(describing: nits))")
        }
    }

    @Test("짝이 없으면 fallback")
    func noPair() {
        #expect(NativeMaxDecision.decide(pair: nil) == .fallback)
    }

    @Test("이 Mac의 목록: 짝의 XDR 프리셋 SDR 최대 500 → preset(500)")
    func thisMac() {
        let pair = PresetPairing.find(in: parsed(thisMacPresets()))
        #expect(NativeMaxDecision.decide(pair: pair) == .preset(500))
    }
}

@Suite("PresetReading: 목록을 한 번 읽는다")
@MainActor
struct PresetReadingTests {
    @Test("가짜 호출: 짝과 N100 판정을 돌려준다")
    func read() {
        let fake = FakeCoreDisplay(slots: thisMacPresets().map { $0.entries as CFDictionary })
        let reading = PresetReading.read(from: CoreDisplayPresetAccess(calls: fake.calls))
        guard case .read(let overview) = reading else {
            Issue.record("읽혀야 함: \(reading)")
            return
        }
        #expect(overview.presetCount == 11)
        #expect(overview.pair?.xdr.id == presetID(xdrHex))
        #expect(overview.pair?.sdr.id == presetID(p3Hex))
        #expect(overview.nativeMax == .preset(500))
        #expect(fake.setCalls.isEmpty)
    }

    @Test("짝이 없는 목록: 짝 nil, 판정 fallback. 읽기는 성공")
    func readWithoutPair() {
        let fake = FakeCoreDisplay(slots: thisMacPresets().dropFirst(2).map { $0.entries as CFDictionary })
        guard case .read(let overview) = PresetReading.read(from: CoreDisplayPresetAccess(calls: fake.calls)) else {
            Issue.record("읽혀야 함")
            return
        }
        #expect(overview.pair == nil)
        #expect(overview.nativeMax == .fallback)
        #expect(overview.presetCount == 9)
    }

    @Test("읽기 실패는 던지지 않고 이유 글을 담는다")
    func unreadable() {
        let fake = FakeCoreDisplay(slots: [])
        fake.declaredSlotCount = 5000
        let reading = PresetReading.read(from: CoreDisplayPresetAccess(calls: fake.calls))
        guard case .unreadable(let reason) = reading else {
            Issue.record("읽지 못해야 함: \(reading)")
            return
        }
        #expect(reason.contains("tooManySlots"))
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

    @Test("XDR 패널 기종 공통: HDR 최대 ≥ 1000인 프리셋이 있으면 목록을 읽고, 짝을 찾고, N100 판정이 fallback이 아니다. 다른 Mac에서 이 테스트가 실패하면 앱 고장이 아니라 그 기종에서 짝을 못 찾은 것이다(기종 보고 자료: 실패 메시지를 그대로 알려 주세요)",
          .enabled(if: liveHasHDRPreset()))
    func readsPairOnAnyXDRModel() throws {
        let display = try #require(builtInDisplayID())
        guard case .read(let overview) = PresetReading.readLive(display: display) else {
            Issue.record("프리셋 목록을 읽지 못함. \(liveReport())")
            return
        }
        #expect(overview.pair != nil, "XDR·SDR 짝을 못 찾음. \(liveReport())")
        #expect(overview.nativeMax != .fallback, "N100 판정이 fallback임(\(overview.nativeMax)). \(liveReport())")
    }

    @Test("이 Mac(MacBookPro18,1)만: 짝 = XDR(P3-1600)·P3-500이고 N100 판정은 preset(500) (macOS 27.2.1에서 확인)",
          .enabled(if: builtInDisplayID() != nil && hardwareModelIdentifier() == "MacBookPro18,1"))
    func readsPairAndNativeMax() throws {
        let display = try #require(builtInDisplayID())
        guard case .read(let overview) = PresetReading.readLive(display: display) else {
            Issue.record("프리셋 목록을 읽지 못함")
            return
        }
        let pair = try #require(overview.pair, "이 Mac에서 XDR·SDR 짝을 못 찾음 (유효 프리셋 \(overview.presetCount)개)")
        #expect(pair.xdr.maxHDRNits == 1600)
        #expect(pair.sdr.maxHDRNits == 500)
        #expect(overview.nativeMax == .preset(500))
    }
}

// 실제 Mac 테스트의 조건·실패 메시지 도우미(읽기만 한다)

/// 내장 디스플레이가 있고 프리셋 중 HDR 최대 ≥ 1000인 것이 있는가(XDR 패널 기종의 조건). 읽기만 한다.
/// `.enabled(if:)`의 조건은 메인 액터 밖에서 불리므로, 메인 액터가 필요한 읽기는 메인으로 보내 기다린다.
private func liveHasHDRPreset() -> Bool {
    let read: @MainActor () -> Bool = {
        guard let display = builtInDisplayID(), let access = try? CoreDisplayPresetAccess(display: display),
              let presets = try? access.presets() else { return false }
        return presets.contains { ($0.maxHDRNits ?? 0) >= PresetPairing.xdrMinimumHDRNits }
    }
    if Thread.isMainThread { return MainActor.assumeIsolated(read) }
    return DispatchQueue.main.sync { MainActor.assumeIsolated(read) }
}

/// 실패 메시지용: 기종 식별자와 유효 프리셋의 이름·SDR/HDR 최대
@MainActor
private func liveReport() -> String {
    let model = hardwareModelIdentifier() ?? "알 수 없음"
    guard let display = builtInDisplayID(), let access = try? CoreDisplayPresetAccess(display: display),
          let presets = try? access.presets() else { return "기종 \(model), 프리셋을 읽지 못함" }
    let lines = presets.map { "\($0.name) (SDR \($0.maxSDRNits.map { "\($0)" } ?? "-"), HDR \($0.maxHDRNits.map { "\($0)" } ?? "-"))" }
    return "기종 \(model), 유효 프리셋 \(presets.count)개: " + lines.joined(separator: "; ")
}
