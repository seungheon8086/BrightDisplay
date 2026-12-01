import Foundation

/// 프리셋 칸 하나를 읽은 결과. 비공개 함수가 준 사전을 형 검사해서 Swift 값으로 바꾼 것이다. (#102)
/// 이 파일은 비공개 API를 부르지 않는다. 가짜 사전으로 테스트할 수 있다.
enum PresetSlot: Equatable {
    /// `PresetValid`가 false인 빈 칸. 개수만 센다.
    case invalid(index: Int)
    case valid(PresetInfo)
    /// 사전이 없거나, 필요한 키가 없거나, 값의 형이 다름. 이유를 담는다.
    case unreadable(index: Int, reason: String)

    var index: Int {
        switch self {
        case .invalid(let index), .unreadable(let index, _): index
        case .valid(let info): info.index
        }
    }

    // 키 이름은 refmode 설계 문서에 적힌 값이다. 우리 기기에서는 `probe preset list --keys`로 실제 키를 본다.
    static let validKey = "PresetValid"
    static let nameKey = "PresetName"
    static let uniqueIDKey = "PresetUniqueID"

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
        guard let uniqueID = identifier(idValue), !uniqueID.isEmpty else {
            return .unreadable(index: index, reason: "\(uniqueIDKey)가 비었거나 문자열·데이터가 아님 (\(typeName(idValue)))")
        }
        return .valid(PresetInfo(index: index, uniqueID: uniqueID, name: name))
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

    /// ID는 문자열이거나 데이터다. 이 Mac(macOS 27.2.1)에서는 16바이트 데이터라서,
    /// 데이터는 소문자 16진수 글자(`ProbeValue.data`의 `text`와 같은 모양)로 바꿔 문자열처럼 다룬다.
    private static func identifier(_ value: Any) -> String? {
        let object = value as CFTypeRef
        if CFGetTypeID(object) == CFDataGetTypeID() {
            return ProbeValue.data((object as! CFData) as Data).text
        }
        return string(value)
    }

    private static func string(_ value: Any) -> String? {
        let object = value as CFTypeRef
        guard CFGetTypeID(object) == CFStringGetTypeID() else { return nil }
        return (object as! CFString) as String
    }
}

/// 유효한 프리셋 하나. 이름은 지역화되고 사용자가 바꿀 수 있으므로 고를 때는 `uniqueID`를 쓴다.
struct PresetInfo: Equatable {
    let index: Int
    let uniqueID: String
    let name: String
}

/// `probe preset set <ID>`가 ID에 맞는 칸을 고른 결과.
enum PresetSelection: Equatable {
    case found(PresetInfo)
    case notFound
    /// 같은 ID가 여럿이면 어느 것인지 알 수 없으므로 바꾸지 않는다.
    case ambiguous([PresetInfo])

    /// 유효한 칸 가운데 `uniqueID`가 정확히 같은 것. 읽지 못한 칸은 맞출 수 없으므로 넘어간다.
    static func select(uniqueID: String, in slots: [PresetSlot]) -> PresetSelection {
        let matches = slots.compactMap { slot -> PresetInfo? in
            guard case .valid(let info) = slot, info.uniqueID == uniqueID else { return nil }
            return info
        }
        switch matches.count {
        case 0: return .notFound
        case 1: return .found(matches[0])
        default: return .ambiguous(matches)
        }
    }
}

// MARK: --keys 출력

/// 사전의 키 하나. 값의 형 이름과 짧게 자른 글자.
struct PresetKeyLine: Equatable {
    let key: String
    let typeName: String
    let valueText: String
}

enum PresetKeyDump {
    static let maximumValueLength = 80

    /// 키 이름 순서로 모든 키를 한 줄씩. 키가 문자열이 아니면 `<형>`으로 적는다.
    static func lines(of dictionary: CFDictionary) -> [PresetKeyLine] {
        let entries = dictionary as NSDictionary
        return entries.allKeys
            .map { key -> PresetKeyLine in
                let value = entries[key]!
                return PresetKeyLine(
                    key: (key as? String) ?? "<\(typeName(key))>",
                    typeName: typeName(value),
                    valueText: shortText(value)
                )
            }
            .sorted { $0.key < $1.key }
    }

    static func shortText(_ value: Any) -> String {
        let object = value as CFTypeRef
        let id = CFGetTypeID(object)
        let text: String
        switch id {
        case CFStringGetTypeID():
            text = (object as! CFString) as String
        case CFBooleanGetTypeID():
            text = CFBooleanGetValue((object as! CFBoolean)) ? "true" : "false"
        case CFNumberGetTypeID():
            text = "\(object as! NSNumber)"
        case CFDataGetTypeID():
            let data = (object as! CFData) as Data
            // ID 데이터(16바이트)를 통째로 볼 수 있게 32바이트까지는 자르지 않는다.
            text = "<\(data.count)바이트> " + ProbeValue.data(data.prefix(32)).text + (data.count > 32 ? "…" : "")
        case CFArrayGetTypeID():
            text = "<원소 \(CFArrayGetCount((object as! CFArray)))개>"
        case CFDictionaryGetTypeID():
            text = "<키 \(CFDictionaryGetCount((object as! CFDictionary)))개>"
        case CFDateGetTypeID():
            text = ((object as! CFDate) as Date).ISO8601Format()
        default:
            text = ""
        }
        let singleLine = text.replacingOccurrences(of: "\n", with: "⏎")
        guard singleLine.count > maximumValueLength else { return singleLine }
        return String(singleLine.prefix(maximumValueLength)) + "…"
    }
}

/// CFTypeID의 이름. 예: "CFString", "CFNumber", "CFBoolean"
func typeName(_ value: Any) -> String {
    let id = CFGetTypeID(value as CFTypeRef)
    return CFCopyTypeIDDescription(id).map { $0 as String } ?? "형 \(id)"
}
