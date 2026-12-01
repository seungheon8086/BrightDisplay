/// `probe preset ...`의 인자. 화면·비공개 API 없이 해석만 한다. (#102)
///
///     preset list [--keys]
///     preset set <PresetUniqueID>
enum PresetArguments: Equatable {
    case list(showKeys: Bool)
    case set(uniqueID: String)

    static let usage = "사용법: probe preset list [--keys] | probe preset set <PresetUniqueID>"

    /// `preset` 뒤의 인자를 받는다.
    static func parse(_ arguments: [String]) -> Result<PresetArguments, ProbeUsageError> {
        switch arguments.first {
        case "list":
            let rest = Array(arguments.dropFirst())
            switch rest {
            case []: return .success(.list(showKeys: false))
            case ["--keys"]: return .success(.list(showKeys: true))
            default: return .failure(ProbeUsageError("list에 알 수 없는 인자: \(rest.joined(separator: " "))"))
            }
        case "set":
            let rest = Array(arguments.dropFirst())
            guard rest.count == 1 else {
                return .failure(ProbeUsageError(rest.isEmpty ? "set에 PresetUniqueID가 필요함" : "set은 인자가 하나: \(rest.joined(separator: " "))"))
            }
            let id = rest[0]
            guard !id.isEmpty else { return .failure(ProbeUsageError("PresetUniqueID가 비어 있음")) }
            guard !id.hasPrefix("-") else { return .failure(ProbeUsageError("알 수 없는 옵션: \(id)")) }
            return .success(.set(uniqueID: id))
        case nil:
            return .failure(ProbeUsageError("list 또는 set이 필요함"))
        case let other?:
            return .failure(ProbeUsageError("알 수 없는 하위 명령: \(other)"))
        }
    }
}

/// 인자 오류. 종료 코드 64.
struct ProbeUsageError: Error, Equatable {
    let message: String

    init(_ message: String) {
        self.message = message
    }
}
