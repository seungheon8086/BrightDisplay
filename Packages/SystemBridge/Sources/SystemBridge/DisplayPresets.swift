import CoreGraphics
import Darwin
import Foundation

// ─────────────────────────────────────────────────────────────────────────────────────────────
// 디스플레이 프리셋 읽기·바꾸기 (#104)
//
// 이 파일에는 두 부분이 있다.
// 1. 순수한 부분: `DisplayPresetID`, `DisplayPreset`, 사전 → 칸(`PresetSlot`), ID 고르기(`PresetSelection`).
//    비공개 함수를 부르지 않으므로 가짜 사전만으로 시험한다.
// 2. 비공개 호출: `CoreDisplayPresetAccess`. CoreDisplay의 비공개 함수를 `dlopen`/`dlsym`으로 불러온다.
//    비공개 함수를 부르는 곳은 이 파일뿐이다. 선언은 추정이고 근거는 `docs/research/private-apis.md`에 있다.
//
// 이름이 비슷한 `…FactoryResetPreset`, `…ResetPreset`, `…SetPresetData`, `…SetPreset`은 부르지 않는다(보정값을 지울 수 있음).
// 감마 테이블·ColorSync를 바꾸는 호출은 없다(P4).
// ─────────────────────────────────────────────────────────────────────────────────────────────

// MARK: - 공개 타입

/// 프리셋 ID. CoreDisplay가 주는 16바이트 데이터(또는 문자열)를 감싼다. 글자로는 소문자 16진수 32글자.
///
/// 프리셋 이름은 지역화되고 사용자가 바꿀 수 있으므로, 프리셋을 가리킬 때는 이 ID를 쓴다.
public struct DisplayPresetID: Hashable, Sendable, CustomStringConvertible {
    /// 소문자 16진수 32글자. 만드는 곳이 둘뿐이라(`init?(hex:)`, `init?(data:)`) 늘 이 모양이다.
    private let hex: String

    /// 소문자 16진수 32글자만 받는다. 대문자, 길이 다름, 16진수 아님은 nil. (상수와 저장 값 읽기용)
    public init?(hex: String) {
        // `utf8`로 보면 한 글자가 한 바이트인 ASCII만 통과한다. 전각 숫자 같은 글자는 여기서 걸린다.
        guard hex.utf8.count == Self.hexLength,
              hex.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) })
        else { return nil }
        self.hex = hex
    }

    /// CoreDisplay가 준 16바이트 데이터로. 길이가 16이 아니면 nil.
    init?(data: Data) {
        guard data.count == Self.byteLength else { return nil }
        hex = data.map { String(format: "%02x", $0) }.joined()
    }

    private static let byteLength = 16
    private static var hexLength: Int { byteLength * 2 }

    public var description: String { hex }
}

/// 유효한 프리셋 하나.
public struct DisplayPreset: Equatable, Sendable {
    /// CoreDisplay의 칸 번호. 빈 칸도 번호를 차지하므로 `presets()` 안의 순서와 같지 않다.
    public let index: Int
    public let id: DisplayPresetID
    public let name: String
    /// `PresetMaxSDRLuminance`(nit). 키가 없거나 숫자가 아니면 nil. 이 값이 없어도 칸은 유효하다.
    public let maxSDRNits: Double?
    /// `PresetMaxHDRLuminance`(nit). 키가 없거나 숫자가 아니면 nil.
    public let maxHDRNits: Double?
    /// 색 관련 키만 뽑아 비교용 글자로 바꾼 것(`PresetSlot.colorKeyNames`). 값은 소수 6자리로 반올림한 글자다.
    /// 필수 키가 하나라도 없거나 숫자가 아니면 **빈 사전**이다(`PresetPairing`은 빈 사전을 짝으로 보지 않는다).
    public let colorKeys: [String: String]

    init(
        index: Int, id: DisplayPresetID, name: String,
        maxSDRNits: Double? = nil, maxHDRNits: Double? = nil, colorKeys: [String: String] = [:]
    ) {
        self.index = index
        self.id = id
        self.name = name
        self.maxSDRNits = maxSDRNits
        self.maxHDRNits = maxHDRNits
        self.colorKeys = colorKeys
    }
}

public enum DisplayPresetError: Error, Equatable, Sendable {
    case frameworkUnavailable(String)
    case symbolMissing(String)
    /// 칸 수가 상한(4096)을 넘었다.
    case tooManySlots(Int)
    /// 이 ID의 유효한 프리셋이 없다.
    case notFound(DisplayPresetID)
    /// 같은 ID가 여러 칸에 있다. 어느 것인지 모르므로 바꾸지 않았다.
    case ambiguous(DisplayPresetID)
}

/// 프리셋 읽기·바꾸기. 실제 구현은 `CoreDisplayPresetAccess`이고, 테스트는 가짜로 바꾼다.
@MainActor
public protocol DisplayPresetAccess: AnyObject {
    /// 유효한 프리셋 목록(칸 순서). 형이 맞지 않는 칸은 빼고, 빠진 칸 수는 구현이 따로 알린다
    /// (`CoreDisplayPresetAccess.skippedSlotCount`).
    func presets() throws(DisplayPresetError) -> [DisplayPreset]
    /// 지금 프리셋의 ID. 번호가 음수이거나 그 칸을 읽지 못하면 nil.
    func activePresetID() throws(DisplayPresetError) -> DisplayPresetID?
    /// `id`가 정확히 한 칸에 맞으면 setter를 **한 번** 부르고 그 반환값을 돌려준다.
    /// 반환값은 성공의 증거가 아니다. 쓰는 쪽이 다시 읽어 확인한다.
    /// 맞는 칸이 없거나 여럿이면 부르지 않고 던진다. 이미 그 프리셋이어도 부른다(건너뛰기는 쓰는 쪽이 정한다).
    @discardableResult
    func select(_ id: DisplayPresetID) throws(DisplayPresetError) -> Bool
}

// MARK: - 사전 → 칸 (순수)

/// 프리셋 칸 하나를 읽은 결과. CoreDisplay가 준 사전을 형 검사해서 Swift 값으로 바꾼 것이다.
enum PresetSlot: Equatable {
    /// `PresetValid`가 false인 빈 칸. 오류가 아니다.
    case invalid(index: Int)
    case valid(DisplayPreset)
    /// 사전이 없거나, 필요한 키가 없거나, 값의 형이 다름. 이유를 담는다.
    case unreadable(index: Int, reason: String)

    // 키 이름은 이 Mac에서 `probe preset list --keys`로 확인한 값이다(docs/research/private-apis.md).
    static let validKey = "PresetValid"
    static let nameKey = "PresetName"
    static let uniqueIDKey = "PresetUniqueID"
    static let maxSDRKey = "PresetMaxSDRLuminance"
    static let maxHDRKey = "PresetMaxHDRLuminance"

    /// 색 비교에 쓰는 키(docs/measurements/d-preset-20261201 3절의 "같은 것": 백색점, 감마, 색 공간, 보정 공간, SDR 최대, 슬라이더 최대).
    /// 이 Mac(macOS 27.2.1)의 유효 프리셋 11개에 모두 있고 값은 CFNumber다. 하나라도 없거나 숫자가 아니면 `colorKeys`는 비어 짝으로 쓰지 않는다.
    static let requiredColorKeys = [
        "PresetWhitePoint", "PresetCustomWhitePointX", "PresetCustomWhitePointY",
        "PresetGammaAd", "PresetColorSpace", "PresetCalibrationSpace",
        "PresetMaxSDRLuminance", "PresetHostMaxSliderBrightness",
    ]
    /// 있으면 같이 비교하는 키. 프리셋마다 있기도 없기도 하다(이 Mac에서 sRGB·HDTV 계열에는 없다). 한쪽에만 있으면 다른 것으로 본다.
    static let optionalColorKeys = ["PresetGTFgamma", "PresetPurePowerGamma", "PresetDefaultTransferFunction"]
    static var colorKeyNames: [String] { requiredColorKeys + optionalColorKeys }

    /// 사전 하나를 칸으로. `dictionary`가 nil이면 읽지 못한 칸이다.
    static func parse(index: Int, dictionary: CFDictionary?) -> PresetSlot {
        guard let dictionary else { return .unreadable(index: index, reason: "사전을 받지 못함") }
        let entries = dictionary as NSDictionary

        guard let validValue = entries[validKey] else {
            return .unreadable(index: index, reason: "\(validKey) 키 없음")
        }
        guard let isValid = boolean(validValue) else {
            return .unreadable(index: index, reason: "\(validKey)가 불·0/1 숫자가 아님 (\(typeName(validValue)))")
        }
        guard isValid else { return .invalid(index: index) }

        guard let nameValue = entries[nameKey] else { return .unreadable(index: index, reason: "\(nameKey) 키 없음") }
        guard let name = string(nameValue) else {
            return .unreadable(index: index, reason: "\(nameKey)가 문자열이 아님 (\(typeName(nameValue)))")
        }
        guard let idValue = entries[uniqueIDKey] else { return .unreadable(index: index, reason: "\(uniqueIDKey) 키 없음") }
        guard let id = identifier(idValue) else {
            return .unreadable(index: index, reason: "\(uniqueIDKey)가 16바이트 데이터나 소문자 16진수 32글자가 아님 (\(typeName(idValue)))")
        }
        return .valid(DisplayPreset(
            index: index, id: id, name: name,
            maxSDRNits: entries[maxSDRKey].flatMap(number), maxHDRNits: entries[maxHDRKey].flatMap(number),
            colorKeys: colorKeys(from: entries)
        ))
    }

    /// 색 키를 비교용 글자로. 필수 키가 없거나 숫자가 아니면, 있는 키가 숫자가 아니거나 유한하지 않으면 빈 사전이다.
    /// 숫자는 소수 6자리로 반올림한다(0.3127이 0.31270000000000003으로 읽혀도 같게). 칸을 읽지 못한 것으로 만들지는 않는다.
    static func colorKeys(from entries: NSDictionary) -> [String: String] {
        var result: [String: String] = [:]
        for key in colorKeyNames {
            guard let value = entries[key] else {
                if requiredColorKeys.contains(key) { return [:] }
                continue
            }
            guard let double = number(value), double.isFinite else { return [:] }
            result[key] = String(format: "%.6f", double)
        }
        return result
    }

    /// CFNumber만 숫자로 본다(CFBoolean은 아니다).
    private static func number(_ value: Any) -> Double? {
        let object = value as CFTypeRef
        guard CFGetTypeID(object) == CFNumberGetTypeID() else { return nil }
        var double = 0.0
        guard CFNumberGetValue((object as! CFNumber), .doubleType, &double) else { return nil }
        return double
    }

    /// CFBoolean 또는 0·1인 CFNumber만 불로 본다.
    private static func boolean(_ value: Any) -> Bool? {
        let object = value as CFTypeRef
        if CFGetTypeID(object) == CFBooleanGetTypeID() { return CFBooleanGetValue((object as! CFBoolean)) }
        if CFGetTypeID(object) == CFNumberGetTypeID() {
            var number: Int64 = 0
            guard CFNumberGetValue((object as! CFNumber), .sInt64Type, &number), number == 0 || number == 1 else { return nil }
            return number == 1
        }
        return nil
    }

    /// ID는 데이터이거나 문자열이다. 이 Mac(macOS 27.2.1)에서는 16바이트 데이터다.
    private static func identifier(_ value: Any) -> DisplayPresetID? {
        let object = value as CFTypeRef
        if CFGetTypeID(object) == CFDataGetTypeID() {
            return DisplayPresetID(data: (object as! CFData) as Data)
        }
        return string(value).flatMap { DisplayPresetID(hex: $0) }
    }

    private static func string(_ value: Any) -> String? {
        let object = value as CFTypeRef
        guard CFGetTypeID(object) == CFStringGetTypeID() else { return nil }
        return (object as! CFString) as String
    }

    /// CFTypeID의 이름. 예: "CFString", "CFNumber", "CFBoolean"
    private static func typeName(_ value: Any) -> String {
        let id = CFGetTypeID(value as CFTypeRef)
        return CFCopyTypeIDDescription(id).map { $0 as String } ?? "형 \(id)"
    }
}

/// 칸 여러 개를 훑은 결과.
struct PresetScan: Equatable {
    var presets: [DisplayPreset] = []
    /// 읽지 못해서 뺀 칸 수. `PresetValid`가 false인 빈 칸은 세지 않는다.
    var skippedSlotCount = 0

    init(slots: [PresetSlot]) {
        for slot in slots {
            switch slot {
            case .valid(let preset): presets.append(preset)
            case .invalid: break
            case .unreadable: skippedSlotCount += 1
            }
        }
    }
}

/// ID에 맞는 칸을 고른 결과.
enum PresetSelection: Equatable {
    case found(DisplayPreset)
    case notFound
    /// 같은 ID가 여럿이면 어느 것인지 알 수 없으므로 바꾸지 않는다.
    case ambiguous([DisplayPreset])

    static func select(id: DisplayPresetID, in presets: [DisplayPreset]) -> PresetSelection {
        let matches = presets.filter { $0.id == id }
        switch matches.count {
        case 0: return .notFound
        case 1: return .found(matches[0])
        default: return .ambiguous(matches)
        }
    }
}

// MARK: - 짝 찾기·N100 판정 (순수)

/// 자동 전환에 쓰는 XDR·SDR 프리셋 짝.
public struct PresetPair: Equatable, Sendable {
    /// HDR 최대가 1000nit 이상인 프리셋(이 Mac에서는 Apple XDR Display, P3-1600)
    public let xdr: DisplayPreset
    /// X와 색 키가 모두 같고 HDR 최대 = SDR 최대인 프리셋(이 Mac에서는 Apple Display, P3-500)
    public let sdr: DisplayPreset
}

/// 프리셋 목록에서 XDR·SDR 짝을 키로 찾는다. 이름과 ID는 보지 않는다(기종마다, 언어마다 다르다).
public enum PresetPairing {
    /// 이 값 이상이면 HDR 여유가 있는 XDR 프리셋 후보다.
    public static let xdrMinimumHDRNits = 1000.0

    /// (X, S)가 **정확히 하나**일 때만 돌려준다. 0개이거나 여럿이면 nil이다(어느 것인지 모르므로 자동 전환을 쓰지 않는다).
    /// - X: `maxHDRNits` ≥ 1000, `colorKeys`가 비어 있지 않음
    /// - S: X와 다른 프리셋, `colorKeys`가 X와 모두 같음, `maxHDRNits` == `maxSDRNits` (둘 다 있어야 함)
    /// - 찾은 X·S의 ID가 목록의 다른 칸에도 있으면(같은 ID가 두 칸) nil이다. `select`가 어느 칸인지 모르므로 바꿀 수 없다(`PresetSelection.ambiguous`).
    public static func find(in presets: [DisplayPreset]) -> PresetPair? {
        var pairs: [PresetPair] = []
        for x in presets {
            guard let hdr = x.maxHDRNits, hdr >= xdrMinimumHDRNits, !x.colorKeys.isEmpty else { continue }
            for s in presets where s.id != x.id && s.colorKeys == x.colorKeys {
                guard let sHDR = s.maxHDRNits, let sSDR = s.maxSDRNits, sHDR == sSDR else { continue }
                pairs.append(PresetPair(xdr: x, sdr: s))
            }
        }
        guard pairs.count == 1, let pair = pairs.first else { return nil }
        let isUnique = [pair.xdr.id, pair.sdr.id].allSatisfy { id in presets.filter { $0.id == id }.count == 1 }
        return isUnique ? pair : nil
    }
}

/// N100(macOS 슬라이더 맨 위의 SDR 흰색) 판정. 앱이 쓸 값을 정하는 입력이다.
/// 기본값 500은 여기 두지 않는다. 앱 설정(`AppSettings.defaultNativeMaxNits`)이 원본이다.
public enum NativeMaxDecision: Equatable, Sendable {
    /// 짝의 XDR 프리셋 `PresetMaxSDRLuminance`(nit)를 N100으로 쓴다.
    case preset(Double)
    /// 짝이 없거나 키가 없거나 쓸 수 없는 값(0 이하, NaN, 무한대)이다. 앱이 기본값을 쓴다.
    case fallback
    /// 값이 1000nit 이상이라 넓힐 구간이 없다. 앱이 사용 불가로 둔다. 값(nit)을 담는다.
    case noBoostRange(Double)

    /// SDR 밝기 상한(P6). 엔진·코어도 각자 1000을 갖고 있고, 여기 값은 이 판정만 쓴다.
    static let sdrCapNits = 1000.0

    public static func decide(pair: PresetPair?) -> NativeMaxDecision {
        guard let nits = pair?.xdr.maxSDRNits, nits.isFinite, nits > 0 else { return .fallback }
        return nits < sdrCapNits ? .preset(nits) : .noBoostRange(nits)
    }
}

/// 프리셋 목록을 한 번 읽은 결과. 앱이 시작 때 부른다.
public struct PresetOverview: Equatable, Sendable {
    /// 읽은 유효 프리셋 수
    public let presetCount: Int
    public let pair: PresetPair?
    public let nativeMax: NativeMaxDecision
}

/// 프리셋 목록을 읽은 결과. 읽기 실패는 던지지 않고 이유를 담는다(진단용).
public enum PresetReading: Equatable, Sendable {
    case read(PresetOverview)
    /// 프레임워크·심볼이 없거나 목록을 읽지 못했다. 이유 글을 담는다. 앱은 N100 기본값을 쓰고 자동 전환을 못 쓴다.
    case unreadable(String)

    /// `access`로 목록을 한 번 읽는다. 아무것도 바꾸지 않는다.
    @MainActor
    public static func read(from access: any DisplayPresetAccess) -> PresetReading {
        do {
            let presets = try access.presets()
            let pair = PresetPairing.find(in: presets)
            return .read(PresetOverview(presetCount: presets.count, pair: pair, nativeMax: .decide(pair: pair)))
        } catch {
            return .unreadable(String(describing: error))
        }
    }

    /// 이 Mac의 CoreDisplay로 `display`의 목록을 읽는다.
    @MainActor
    public static func readLive(display: CGDirectDisplayID) -> PresetReading {
        do {
            return read(from: try CoreDisplayPresetAccess(display: display))
        } catch {
            return .unreadable(String(describing: error))
        }
    }
}

// MARK: - 비공개 호출

/// CoreDisplay 비공개 프레임워크의 프리셋 함수. `dlopen`/`dlsym`으로 불러오고 링크하지 않는다. (#104)
///
/// 쓰는 함수는 셋(`GetPresetCount`, `GetActivePresetIndex`, `CopyPreset`)에 setter(`SetActivePresetIndex`)다.
/// 읽기 셋 가운데 하나라도 없으면 `init`이 던진다. setter만 없으면 `init`은 되고 `select`가 던진다.
@MainActor
public final class CoreDisplayPresetAccess: DisplayPresetAccess {
    // 추정 선언. CGDirectDisplayID는 UInt32.
    typealias GetPresetCount = @convention(c) (CGDirectDisplayID) -> UInt32
    typealias GetActivePresetIndex = @convention(c) (CGDirectDisplayID) -> Int32
    /// 이름이 Copy이므로 돌려받은 사전은 우리가 놓아야 한다(+1).
    typealias CopyPreset = @convention(c) (CGDirectDisplayID, UInt32) -> Unmanaged<CFDictionary>?
    private typealias SetActivePresetIndex = @convention(c) (CGDirectDisplayID, UInt32) -> Bool

    /// 진단(`PrivateAPIDiagnostics`)도 이 경로와 아래 이름·함수 형식을 쓴다. 한 곳에서만 적는다.
    static let frameworkPath = "/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay"
    public static let countSymbol = "CoreDisplay_Display_GetPresetCount"
    public static let activeIndexSymbol = "CoreDisplay_Display_GetActivePresetIndex"
    public static let copySymbol = "CoreDisplay_Display_CopyPreset"
    public static let setSymbol = "CoreDisplay_Display_SetActivePresetIndex"

    /// 칸 수 상한. 넘으면 읽지 않고 `tooManySlots`로 끝낸다.
    public static let maximumSlotCount = 4096

    /// 실제 함수 호출을 감싼 것. 계산과 순서를 실제 `dlsym` 없이 시험하려고 나눴다. `DisplayServicesSlider.Calls`와 같은 방식이다.
    struct Calls {
        var slotCount: () -> Int
        /// 음수는 "없음"
        var activeIndex: () -> Int
        /// 칸 하나의 사전. 함수가 nil을 주면 nil.
        var copySlot: (Int) -> CFDictionary?
        /// nil이면 setter 심볼이 없다. 부른 결과(Bool)를 그대로 돌려준다.
        var setActiveIndex: ((Int) -> Bool)?
    }

    private let calls: Calls

    /// 마지막 `presets()`(와 `select`의 훑기)에서 읽지 못해 뺀 칸 수. `PresetValid`가 false인 빈 칸은 세지 않는다.
    public private(set) var skippedSlotCount = 0

    /// 프레임워크와 읽기 함수 셋을 불러온다. 하나라도 없으면 던진다. 아무것도 부르지 않는다.
    /// setter가 없어도 던지지 않는다. 그때는 `select`가 `symbolMissing`을 던진다.
    public init(display: CGDirectDisplayID) throws(DisplayPresetError) {
        guard let handle = dlopen(Self.frameworkPath, RTLD_LAZY | RTLD_LOCAL) else {
            throw .frameworkUnavailable(dlerror().map { String(cString: $0) } ?? "이유 모름")
        }
        guard let count = dlsym(handle, Self.countSymbol) else { throw .symbolMissing(Self.countSymbol) }
        guard let active = dlsym(handle, Self.activeIndexSymbol) else { throw .symbolMissing(Self.activeIndexSymbol) }
        guard let copy = dlsym(handle, Self.copySymbol) else { throw .symbolMissing(Self.copySymbol) }
        let countFunction = unsafeBitCast(count, to: GetPresetCount.self)
        let activeFunction = unsafeBitCast(active, to: GetActivePresetIndex.self)
        let copyFunction = unsafeBitCast(copy, to: CopyPreset.self)
        let setFunction = dlsym(handle, Self.setSymbol).map { unsafeBitCast($0, to: SetActivePresetIndex.self) }
        calls = Calls(
            slotCount: { Int(countFunction(display)) },
            activeIndex: { Int(activeFunction(display)) },
            // `Unmanaged`: 참조 횟수를 Swift가 관리하지 않는 참조. `takeRetainedValue()`는 "이미 +1로 받았으니
            // 이 값이 사라질 때 놓아 달라"는 뜻이다. Copy 함수가 준 사전은 이렇게 받아야 새지 않는다.
            copySlot: { copyFunction(display, UInt32($0))?.takeRetainedValue() },
            setActiveIndex: setFunction.map { function in { function(display, UInt32($0)) } }
        )
    }

    /// 테스트용: 호출을 가짜로 바꿔 만든다.
    init(calls: Calls) {
        self.calls = calls
    }

    public func presets() throws(DisplayPresetError) -> [DisplayPreset] {
        try scan().presets
    }

    public func activePresetID() throws(DisplayPresetError) -> DisplayPresetID? {
        let index = calls.activeIndex()
        guard index >= 0, index < calls.slotCount() else { return nil }
        guard case .valid(let preset) = PresetSlot.parse(index: index, dictionary: calls.copySlot(index)) else { return nil }
        return preset.id
    }

    @discardableResult
    public func select(_ id: DisplayPresetID) throws(DisplayPresetError) -> Bool {
        // setter가 없으면 훑기 전에 끝낸다. 어차피 바꿀 수 없다.
        guard let setActiveIndex = calls.setActiveIndex else { throw .symbolMissing(Self.setSymbol) }
        switch PresetSelection.select(id: id, in: try scan().presets) {
        case .notFound: throw .notFound(id)
        case .ambiguous: throw .ambiguous(id)
        case .found(let preset): return setActiveIndex(preset.index)
        }
    }

    /// 모든 칸을 읽는다. 칸 수가 상한을 넘으면 읽지 않고 던진다.
    private func scan() throws(DisplayPresetError) -> PresetScan {
        let count = calls.slotCount()
        guard count <= Self.maximumSlotCount else { throw .tooManySlots(count) }
        let scan = PresetScan(slots: (0..<count).map { PresetSlot.parse(index: $0, dictionary: calls.copySlot($0)) })
        skippedSlotCount = scan.skippedSlotCount
        return scan
    }
}
