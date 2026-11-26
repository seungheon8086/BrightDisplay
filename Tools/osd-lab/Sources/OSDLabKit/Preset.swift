import Foundation

/// 모양 값을 JSON 파일로 저장·불러온다. `~/bright-data/osd-lab/presets/<이름>.json` (저장소 밖)
enum Preset {
    enum PresetError: Error, Equatable, CustomStringConvertible {
        case invalidName(String)
        case notFound(String)
        case unreadable(String)
        case invalidValues([String])
        case cannotWrite(String)

        var description: String {
            switch self {
            case .invalidName(let name): "프리셋 이름은 영문·숫자·-·_ 1–32자: \(name)"
            case .notFound(let path): "프리셋이 없음: \(path)"
            case .unreadable(let reason): "프리셋을 읽을 수 없음: \(reason)"
            case .invalidValues(let problems): "프리셋 값이 틀림: " + problems.joined(separator: "; ")
            case .cannotWrite(let reason): "프리셋을 쓸 수 없음: \(reason)"
            }
        }
    }

    static func isValidName(_ name: String) -> Bool {
        guard (1...32).contains(name.count) else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    static func data(for style: OSDStyle) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(style)
    }

    /// 틀린 JSON이나 범위 밖 값은 거부한다.
    static func style(from data: Data) -> Result<OSDStyle, PresetError> {
        let style: OSDStyle
        do {
            style = try JSONDecoder().decode(OSDStyle.self, from: data)
        } catch {
            return .failure(.unreadable("\(error)"))
        }
        let problems = style.problems()
        return problems.isEmpty ? .success(style) : .failure(.invalidValues(problems))
    }

    static func defaultFolder() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("bright-data/osd-lab/presets", isDirectory: true)
    }

    static func save(_ style: OSDStyle, name: String, in folder: URL = defaultFolder()) -> Result<URL, PresetError> {
        guard isValidName(name) else { return .failure(.invalidName(name)) }
        let url = folder.appendingPathComponent("\(name).json")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data(for: style).write(to: url, options: .atomic)
            return .success(url)
        } catch {
            return .failure(.cannotWrite(error.localizedDescription))
        }
    }

    static func load(name: String, in folder: URL = defaultFolder()) -> Result<OSDStyle, PresetError> {
        guard isValidName(name) else { return .failure(.invalidName(name)) }
        let url = folder.appendingPathComponent("\(name).json")
        guard let data = try? Data(contentsOf: url) else { return .failure(.notFound(url.path)) }
        return style(from: data)
    }
}
