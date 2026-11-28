import Foundation

/// 표준 입력 한 줄을 해석한 명령. 값은 해석할 때 검사한다(범위 밖·NaN·무한대는 거부).
enum LabCommand: Equatable {
    case capture(seconds: Double)
    case show
    /// `record [초] [stripes]`: 진짜·앱 OSD가 나타나고 사라지는 동안을 시간순으로 잰다(#78).
    case record(seconds: Double, stripes: Bool)
    /// `state [초]`: 화면 상태 후보 신호를 0.25초마다 읽어 바뀐 값만 남긴다.
    case state(seconds: Double)
    case compare
    /// `compare`에 옵션이 붙은 것. `side`는 앱 OSD를 옆으로 옮겨 진짜와 나란히, `hold`는 캡처 뒤 앱 OSD를 더 띄워 두는 시간(초).
    /// 옵션이 없는 `compare`는 `.compare` 하나로 둔다(기존 해석·시험을 그대로).
    case compareWith(side: Bool, hold: Double)
    case level(Double)
    case color(ColorSpec)
    case set(StyleField, value: String)
    case save(String)
    case load(String)
    case status
    case note(String)
    case help
    case quit
    /// 빈 줄. 자동 종료 시간만 연장한다.
    case extend

    static let defaultCaptureSeconds = 6.0
    static let captureSecondsRange = 1.0...30.0
    static let defaultRecordSeconds = 5.0
    static let recordSecondsRange = 1.0...15.0
    static let defaultStateSeconds = 10.0
    static let stateSecondsRange = 2.0...60.0
    static let levelRange = 0.0...2.0
    /// `compare --hold`의 범위(초)
    static let holdRange = 0.5...60.0

    struct ParseError: Error, Equatable, CustomStringConvertible {
        let description: String
    }

    static func parse(_ line: String) -> Result<LabCommand, ParseError> {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .success(.extend) }
        let words = trimmed.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let name = words[0].lowercased()
        let rest = Array(words.dropFirst())

        func fail(_ message: String) -> Result<LabCommand, ParseError> { .failure(ParseError(description: message)) }
        func noArguments(_ command: LabCommand) -> Result<LabCommand, ParseError> {
            rest.isEmpty ? .success(command) : fail("\(name)은 인자가 없음")
        }

        switch name {
        case "capture":
            guard rest.count <= 1 else { return fail("사용법: capture [초]") }
            guard let text = rest.first else { return .success(.capture(seconds: defaultCaptureSeconds)) }
            guard let seconds = Double(text), seconds.isFinite else { return fail("capture 초는 숫자여야 함: \(text)") }
            guard captureSecondsRange.contains(seconds) else {
                return fail("capture 초는 \(captureSecondsRange.lowerBound)–\(captureSecondsRange.upperBound): \(seconds)")
            }
            return .success(.capture(seconds: seconds))
        case "show": return noArguments(.show)
        case "record":
            // 낱말 순서는 상관없다: 숫자(초) 하나와 stripes 하나까지. 같은 낱말 두 번, 모르는 낱말은 거부.
            let usage = "사용법: record [초] [stripes] (초 \(recordSecondsRange.lowerBound)–\(recordSecondsRange.upperBound))"
            var seconds: Double?
            var stripes = false
            for word in rest {
                if word.lowercased() == "stripes" {
                    guard !stripes else { return fail("stripes를 두 번 줬다. \(usage)") }
                    stripes = true
                } else if let value = Double(word) {
                    guard seconds == nil else { return fail("초를 두 번 줬다. \(usage)") }
                    guard value.isFinite else { return fail("record 초는 유한한 숫자여야 함: \(word)") }
                    guard recordSecondsRange.contains(value) else {
                        return fail("record 초는 \(recordSecondsRange.lowerBound)–\(recordSecondsRange.upperBound): \(value)")
                    }
                    seconds = value
                } else {
                    return fail("모르는 낱말: \(word). \(usage)")
                }
            }
            return .success(.record(seconds: seconds ?? defaultRecordSeconds, stripes: stripes))
        case "state":
            guard rest.count <= 1 else { return fail("사용법: state [초]") }
            guard let text = rest.first else { return .success(.state(seconds: defaultStateSeconds)) }
            guard let seconds = Double(text), seconds.isFinite else { return fail("state 초는 숫자여야 함: \(text)") }
            guard stateSecondsRange.contains(seconds) else {
                return fail("state 초는 \(stateSecondsRange.lowerBound)–\(stateSecondsRange.upperBound): \(seconds)")
            }
            return .success(.state(seconds: seconds))
        case "compare":
            if rest.isEmpty { return .success(.compare) }
            var side = false
            var hold = 0.0
            var index = 0
            while index < rest.count {
                switch rest[index].lowercased() {
                case "side":
                    side = true
                case "--hold":
                    guard index + 1 < rest.count else { return fail("사용법: compare [side] [--hold <초>]") }
                    index += 1
                    guard let seconds = Double(rest[index]), seconds.isFinite else { return fail("--hold 초는 숫자여야 함: \(rest[index])") }
                    guard holdRange.contains(seconds) else {
                        return fail("--hold 초는 \(holdRange.lowerBound)–\(holdRange.upperBound): \(seconds)")
                    }
                    hold = seconds
                default:
                    return fail("사용법: compare [side] [--hold <초>]. 모르는 옵션: \(rest[index])")
                }
                index += 1
            }
            return .success(.compareWith(side: side, hold: hold))
        case "status": return noArguments(.status)
        case "help": return noArguments(.help)
        case "quit": return noArguments(.quit)
        case "level":
            guard rest.count == 1 else { return fail("사용법: level <0–2>") }
            guard let value = Double(rest[0]), value.isFinite else { return fail("level은 숫자여야 함: \(rest[0])") }
            guard levelRange.contains(value) else {
                return fail("level은 \(levelRange.lowerBound)–\(levelRange.upperBound): \(value)")
            }
            return .success(.level(value))
        case "color":
            guard rest.count == 1 else { return fail("사용법: color <#RRGGBB>") }
            guard case .rgba? = ColorSpec.parse(rest[0], allowNone: false), let color = ColorSpec.parse(rest[0], allowNone: false) else {
                return fail("color는 #RRGGBB 형식: \(rest[0])")
            }
            return .success(.color(color))
        case "set":
            guard rest.count == 2 else { return fail("사용법: set <이름> <값>. 이름: \(StyleField.allCases.map(\.rawValue).joined(separator: " "))") }
            guard let field = StyleField.allCases.first(where: { $0.rawValue.lowercased() == rest[0].lowercased() }) else {
                return fail("모르는 이름: \(rest[0]). 이름: \(StyleField.allCases.map(\.rawValue).joined(separator: " "))")
            }
            // 값 검사는 모양 값 쪽에 한 곳뿐이다. 버려지는 복사본에 적용해 본다.
            var scratch = OSDStyle()
            do throws(OSDStyle.SetError) {
                try scratch.set(field, to: rest[1])
            } catch {
                return fail("\(error)")
            }
            return .success(.set(field, value: rest[1]))
        case "save", "load":
            guard rest.count == 1 else { return fail("사용법: \(name) <이름>") }
            guard Preset.isValidName(rest[0]) else { return fail("프리셋 이름은 영문·숫자·-·_ 1–32자: \(rest[0])") }
            return .success(name == "save" ? .save(rest[0]) : .load(rest[0]))
        case "note":
            let text = words.dropFirst().joined(separator: " ")
            return text.isEmpty ? fail("사용법: note <글>") : .success(.note(text))
        default:
            return fail("모르는 명령: \(words[0]). help를 보라")
        }
    }
}
