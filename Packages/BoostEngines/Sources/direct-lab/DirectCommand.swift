import SystemBridge
import BoostEngines

/// direct-lab이 실행 중에 터미널에서 받는 명령 (#34)
enum DirectCommand: Equatable {
    /// `level <nit>`
    case level(Double)
    /// `cap <nit>` (단계 ③)
    case cap(Double)
    /// 빈 줄 또는 `ok`: 15초 안이면 확인, 120초 타이머 연장
    case confirm
    case restore
    /// 단계 ①에서 쓴 값이 원래보다 낮을 때만. 되돌리지 않고 종료한다.
    case detach
    case status
    case note(String)
    /// restore 후 종료
    case quit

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
    /// 숫자는 Swift `Double(String)`이 읽는 대로 받는다(nan, inf 포함). 범위 검사는 `DirectWriteRules`가 한다.
    static func parse(_ line: String) -> Result<DirectCommand, ParseError> {
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return .success(.confirm) }
        let command = first.lowercased()
        let arguments = Array(words.dropFirst())

        switch command {
        case "level": return number(command, arguments).map(DirectCommand.level)
        case "cap": return number(command, arguments).map(DirectCommand.cap)
        case "ok": return noArguments(command, arguments, .confirm)
        case "restore": return noArguments(command, arguments, .restore)
        case "detach": return noArguments(command, arguments, .detach)
        case "status": return noArguments(command, arguments, .status)
        case "quit": return noArguments(command, arguments, .quit)
        case "note": return note(line, commandWord: first)
        default: return .failure(.unknownCommand(first))
        }
    }

    /// `note` 뒤의 글을 줄에서 그대로 꺼낸다. 글 안의 공백과 대소문자는 그대로 두고, 앞뒤 공백만 뗀다.
    private static func note(_ line: String, commandWord: String) -> Result<DirectCommand, ParseError> {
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

    private static func noArguments(_ command: String, _ arguments: [String], _ result: DirectCommand) -> Result<DirectCommand, ParseError> {
        arguments.isEmpty ? .success(result) : .failure(.extraArguments(command: command))
    }
}
