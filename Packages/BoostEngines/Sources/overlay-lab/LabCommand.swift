/// overlay-lab이 실행 중에 터미널에서 받는 명령 (#22)
enum LabCommand: Equatable {
    /// `k <배율>`: apply(targetNits: 500 × 배율)
    case factor(Double)
    /// `edr <h>`: "headroom만 요청" 내용으로 apply(targetNits: 500 × h)
    case headroomOnly(Double)
    /// `nits <값>`: apply(targetNits:)를 그대로 부른다 (Claude 제안 3)
    case nits(Double)
    /// `off`: reset()
    case off
    /// `status`: 현재 상태와 NSScreen 값을 보여 주고 기록한다 (Claude 제안 3)
    case status
    /// `quit`: reset 후 종료
    case quit
    /// 빈 줄: 타이머 연장
    case extend
    /// `note <글>`: 글을 그대로 기록한다. 타이머를 연장하고 오버레이 상태는 바꾸지 않는다.
    case note(String)

    enum ParseError: Error, Equatable, CustomStringConvertible {
        case unknownCommand(String)
        case missingNumber(command: String)
        case missingText(command: String)
        case notANumber(command: String, text: String)
        case extraArguments(command: String)

        var description: String {
            switch self {
            case .unknownCommand(let word): "모르는 명령: \(word)"
            case .missingNumber(let command): "\(command) 뒤에 숫자가 필요하다"
            case .missingText(let command): "\(command) 뒤에 글이 필요하다"
            case .notANumber(let command, let text): "\(command)의 인자를 숫자로 읽을 수 없다: \(text)"
            case .extraArguments(let command): "\(command)에 인자가 너무 많다"
            }
        }
    }

    /// 한 줄을 해석한다. 앞뒤 공백은 무시하고, 공백만 있는 줄은 빈 줄로 본다. 명령 이름은 대소문자를 가리지 않는다.
    ///
    /// 숫자는 Swift `Double(String)`이 읽는 대로 받는다(nan, inf 포함). 범위 검사는 엔진이 한다.
    static func parse(_ line: String) -> Result<LabCommand, ParseError> {
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return .success(.extend) }
        let command = first.lowercased()
        let arguments = Array(words.dropFirst())

        switch command {
        case "k": return number(command, arguments).map(LabCommand.factor)
        case "edr": return number(command, arguments).map(LabCommand.headroomOnly)
        case "nits": return number(command, arguments).map(LabCommand.nits)
        case "off": return noArguments(command, arguments, .off)
        case "status": return noArguments(command, arguments, .status)
        case "quit": return noArguments(command, arguments, .quit)
        case "note": return note(line, commandWord: first)
        default: return .failure(.unknownCommand(first))
        }
    }

    /// `note` 뒤의 글을 줄에서 그대로 꺼낸다. 글 안의 공백과 대소문자는 그대로 두고, 앞뒤 공백만 뗀다.
    private static func note(_ line: String, commandWord: String) -> Result<LabCommand, ParseError> {
        var text = line.drop(while: \.isWhitespace).dropFirst(commandWord.count).drop(while: \.isWhitespace)
        while let last = text.last, last.isWhitespace { text.removeLast() }
        guard !text.isEmpty else { return .failure(.missingText(command: "note")) }
        return .success(.note(String(text)))
    }

    private static func number(_ command: String, _ arguments: [String]) -> Result<Double, ParseError> {
        guard let text = arguments.first else { return .failure(.missingNumber(command: command)) }
        guard arguments.count == 1 else { return .failure(.extraArguments(command: command)) }
        guard let value = Double(text) else { return .failure(.notANumber(command: command, text: text)) }
        return .success(value)
    }

    private static func noArguments(_ command: String, _ arguments: [String], _ result: LabCommand) -> Result<LabCommand, ParseError> {
        arguments.isEmpty ? .success(result) : .failure(.extraArguments(command: command))
    }
}
