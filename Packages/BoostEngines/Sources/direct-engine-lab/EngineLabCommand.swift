/// direct-engine-lab이 실행 중에 터미널에서 받는 명령 (#46). overlay-lab `LabCommand`와 같은 꼴이다.
enum EngineLabCommand: Equatable {
    /// `nits <n>`: `apply(targetNits: n)`
    case nits(Double)
    /// `off`: `reset()`. 비상 경로(긴급 해제, 오류, 앱 종료)와 같다
    case off
    /// `release`: `release()`. 앱의 보통 끄기와 같다(#97). 램프로 macOS 100% 값까지 내려오고, 확인되면 흔들지 않는다. 프리셋 되돌리기는 그 뒤(#104)
    case release
    /// `suspend`: `resetKeepingPreset()`. 앱의 잠자기와 같다(#104 G1). 레벨·cap만 되돌리고 프리셋과 저장소의 원래 프리셋 ID는 둔다. 뒤의 `off`나 다음 실행이 되돌린다
    case suspend
    /// `status`: 마지막 스냅숏 값과 엔진 상태를 한 줄로
    case status
    /// `xdr on` 또는 `xdr off`: `setXDR(enabled:)`. 메뉴의 XDR 토글과 같다(#104)
    case xdr(Bool)
    /// `preset`: `presetKind()`를 보여 준다(#104)
    case preset
    /// `note <글>`: 기록에 메모
    case note(String)
    /// `extend` 또는 빈 줄: 자동 종료 시계를 처음부터
    case extend
    /// `quit`: reset 후 종료
    case quit

    enum ParseError: Error, Equatable, CustomStringConvertible {
        case unknownCommand(String)
        case missingNumber(command: String)
        case missingText(command: String)
        case notANumber(command: String, text: String)
        case extraArguments(command: String)
        case missingOnOff(command: String)
        case notOnOff(command: String, text: String)

        var description: String {
            switch self {
            case .unknownCommand(let word): "모르는 명령: \(word)"
            case .missingNumber(let command): "\(command) 뒤에 숫자가 필요하다"
            case .missingText(let command): "\(command) 뒤에 글이 필요하다"
            case .notANumber(let command, let text): "\(command)의 인자를 숫자로 읽을 수 없다: \(text)"
            case .extraArguments(let command): "\(command)에 인자가 너무 많다"
            case .missingOnOff(let command): "\(command) 뒤에 on 또는 off가 필요하다"
            case .notOnOff(let command, let text): "\(command)의 인자는 on 또는 off여야 한다: \(text)"
            }
        }
    }

    /// 한 줄을 해석한다. 앞뒤 공백은 무시하고, 공백만 있는 줄은 `extend`로 본다. 명령 이름은 대소문자를 가리지 않는다.
    /// 숫자는 Swift `Double(String)`이 읽는 대로 받는다(nan, inf 포함). 범위 검사는 엔진 `apply`가 한다.
    static func parse(_ line: String) -> Result<EngineLabCommand, ParseError> {
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return .success(.extend) }
        let command = first.lowercased()
        let arguments = Array(words.dropFirst())

        switch command {
        case "nits": return number(command, arguments).map(EngineLabCommand.nits)
        case "off": return noArguments(command, arguments, .off)
        case "release": return noArguments(command, arguments, .release)
        case "suspend": return noArguments(command, arguments, .suspend)
        case "status": return noArguments(command, arguments, .status)
        case "xdr": return onOff(command, arguments).map(EngineLabCommand.xdr)
        case "preset": return noArguments(command, arguments, .preset)
        case "extend": return noArguments(command, arguments, .extend)
        case "quit": return noArguments(command, arguments, .quit)
        case "note": return note(line, commandWord: first)
        default: return .failure(.unknownCommand(first))
        }
    }

    /// `note` 뒤의 글을 줄에서 그대로 꺼낸다. 글 안의 공백과 대소문자는 그대로 두고, 앞뒤 공백만 뗀다.
    private static func note(_ line: String, commandWord: String) -> Result<EngineLabCommand, ParseError> {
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

    /// `on` 또는 `off`(대소문자 무시) 하나만 받는다.
    private static func onOff(_ command: String, _ arguments: [String]) -> Result<Bool, ParseError> {
        guard let text = arguments.first else { return .failure(.missingOnOff(command: command)) }
        guard arguments.count == 1 else { return .failure(.extraArguments(command: command)) }
        switch text.lowercased() {
        case "on": return .success(true)
        case "off": return .success(false)
        default: return .failure(.notOnOff(command: command, text: text))
        }
    }

    private static func noArguments(_ command: String, _ arguments: [String], _ result: EngineLabCommand) -> Result<EngineLabCommand, ParseError> {
        arguments.isEmpty ? .success(result) : .failure(.extraArguments(command: command))
    }
}
