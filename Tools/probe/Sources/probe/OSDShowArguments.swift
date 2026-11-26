import Foundation

/// `probe osd show`의 인자. 화면·비공개 API 없이 해석만 한다. (#63)
struct OSDShowArguments: Equatable {
    var filled: Int
    var total: Int
    var image: Int
    var fadeMilliseconds: Int
    var priority: Int

    // 기본값은 모두 가설이다. 공개 출처를 찾지 못했다(docs/research/native-osd.md). 사용자 시험 결과로 고친다.
    static let defaultImage = 1
    static let defaultFadeMilliseconds = 1500
    static let defaultPriority = 0x1f4

    static let totalRange = 1...64
    static let fadeRange = 100...30_000

    enum ParseError: Error, Equatable {
        /// 모르는 옵션, 값 없음, 숫자가 아님, 중복 옵션 등
        case usage(String)
        /// 범위 밖
        case outOfRange(String)

        var message: String {
            switch self {
            case .usage(let text), .outOfRange(let text): return text
            }
        }
    }

    /// `--filled`와 `--total`은 필수. 나머지는 기본값이 있다.
    static func parse(_ arguments: [String]) -> Result<OSDShowArguments, ParseError> {
        var values: [String: Int] = [:]
        var index = 0
        let known: Set<String> = ["--filled", "--total", "--image", "--fade-ms", "--priority"]
        while index < arguments.count {
            let name = arguments[index]
            guard known.contains(name) else { return .failure(.usage("모르는 옵션: \(name)")) }
            guard values[name] == nil else { return .failure(.usage("\(name)을 두 번 줬음")) }
            guard index + 1 < arguments.count else { return .failure(.usage("\(name)의 값이 없음")) }
            guard let value = Int(arguments[index + 1]) else {
                return .failure(.usage("\(name)은 정수여야 함: \(arguments[index + 1])"))
            }
            values[name] = value
            index += 2
        }
        guard let total = values["--total"] else { return .failure(.usage("--total이 필요함")) }
        guard let filled = values["--filled"] else { return .failure(.usage("--filled가 필요함")) }
        guard totalRange.contains(total) else {
            return .failure(.outOfRange("--total은 \(totalRange.lowerBound)–\(totalRange.upperBound): \(total)"))
        }
        guard (0...total).contains(filled) else {
            return .failure(.outOfRange("--filled는 0–\(total)(--total 이하): \(filled)"))
        }
        let fade = values["--fade-ms"] ?? defaultFadeMilliseconds
        guard fadeRange.contains(fade) else {
            return .failure(.outOfRange("--fade-ms는 \(fadeRange.lowerBound)–\(fadeRange.upperBound): \(fade)"))
        }
        let image = values["--image"] ?? defaultImage
        guard image >= 0 else { return .failure(.outOfRange("--image는 0 이상: \(image)")) }
        let priority = values["--priority"] ?? defaultPriority
        guard priority >= 0 else { return .failure(.outOfRange("--priority는 0 이상: \(priority)")) }
        return .success(OSDShowArguments(filled: filled, total: total, image: image, fadeMilliseconds: fade, priority: priority))
    }
}
