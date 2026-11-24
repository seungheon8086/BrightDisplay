import BoostEngines

/// 시작 인자를 해석한 결과 (#22 Claude 제안 2, 6)
///
///     overlay-lab [--path metal|layer] [--headroom unset|match] [--compositing multiply|over]
///                 [--area full|left] [--filter-on root|sublayer] [--reveal immediate|deferred]
///                 [--inset 0|1] [--redraw once|continuous|burst] [--out <폴더>]
///     overlay-lab patterns <폴더>
enum LabInvocation: Equatable {
    case run(LabOptions)
    case patterns(folder: String)
    case help
}

struct LabOptions: Equatable {
    var configuration = OverlayConfiguration()
    /// nil이면 ~/bright-data/overlay-lab/<YYYYMMDD-HHMMSS>/
    var outputFolder: String?
}

struct UsageError: Error, Equatable, CustomStringConvertible {
    let description: String
}

extension LabInvocation {
    static let usage = """
        사용법:
          swift run overlay-lab [--path metal|layer] [--headroom unset|match] [--compositing multiply|over] [--area full|left]
                                [--filter-on root|sublayer] [--reveal immediate|deferred] [--inset 0|1]
                                [--redraw once|continuous|burst] [--out <폴더>]
          swift run overlay-lab patterns <폴더>
        기본값: --path metal --headroom match --compositing multiply --area full --filter-on root --reveal immediate --inset 0 --redraw once
        --out 기본값: ~/bright-data/overlay-lab/<YYYYMMDD-HHMMSS>/
        """

    /// 모르는 인자, 값이 빠지거나 틀린 인자, 같은 인자를 두 번 준 경우는 거부한다.
    static func parse(_ arguments: [String]) -> Result<LabInvocation, UsageError> {
        if arguments.first == "patterns" {
            guard arguments.count == 2 else { return .failure(UsageError(description: "patterns 뒤에 폴더 하나가 필요하다")) }
            return .success(.patterns(folder: arguments[1]))
        }
        if arguments.contains("--help") || arguments.contains("-h") {
            return .success(.help)
        }

        var options = LabOptions()
        var seen: Set<String> = []
        var index = 0
        while index < arguments.count {
            let name = arguments[index]
            guard ["--path", "--headroom", "--compositing", "--area", "--filter-on", "--reveal", "--inset", "--redraw", "--out"].contains(name) else {
                return .failure(UsageError(description: "모르는 인자: \(name)"))
            }
            guard index + 1 < arguments.count else {
                return .failure(UsageError(description: "\(name) 뒤에 값이 필요하다"))
            }
            guard seen.insert(name).inserted else {
                return .failure(UsageError(description: "같은 인자를 두 번 줬다: \(name)"))
            }
            let value = arguments[index + 1]
            switch name {
            case "--path":
                guard let path = OverlayConfiguration.EDRPath(rawValue: value) else { return invalid(name, value) }
                options.configuration.path = path
            case "--headroom":
                guard let mode = OverlayConfiguration.HeadroomMode(rawValue: value) else { return invalid(name, value) }
                options.configuration.headroom = mode
            case "--compositing":
                guard let compositing = OverlayConfiguration.Compositing(rawValue: value) else { return invalid(name, value) }
                options.configuration.compositing = compositing
            case "--area":
                guard let area = OverlayConfiguration.Area(rawValue: value) else { return invalid(name, value) }
                options.configuration.area = area
            case "--filter-on":
                guard let target = OverlayConfiguration.FilterTarget(rawValue: value) else { return invalid(name, value) }
                options.configuration.filterOn = target
            case "--reveal":
                guard let reveal = OverlayConfiguration.Reveal(rawValue: value) else { return invalid(name, value) }
                options.configuration.reveal = reveal
            case "--inset":
                guard let inset = OverlayConfiguration.inset(argument: value) else { return invalid(name, value) }
                options.configuration.inset = inset
            case "--redraw":
                guard let redraw = OverlayConfiguration.Redraw(rawValue: value) else { return invalid(name, value) }
                options.configuration.redraw = redraw
            default:  // --out
                options.outputFolder = value
            }
            index += 2
        }
        return .success(.run(options))
    }

    private static func invalid(_ name: String, _ value: String) -> Result<LabInvocation, UsageError> {
        .failure(UsageError(description: "\(name)의 값이 틀렸다: \(value)"))
    }
}

extension OverlayConfiguration {
    /// `--inset`의 값과 events.csv의 `inset` 열은 "0" 또는 "1"이다. 다른 값은 nil.
    static func inset(argument: String) -> Bool? {
        switch argument {
        case "0": false
        case "1": true
        default: nil
        }
    }

    var insetArgument: String { inset ? "1" : "0" }
}

/// 종료 코드 (Claude가 정함, PR에 적는다)
enum LabExitCode {
    /// `quit` 명령, 표준 입력 EOF, patterns 완료, 도움말
    static let normal: Int32 = 0
    /// 실행 실패: 기록 파일, 단축키 등록, 내장 화면 없음, 기록 쓰기 실패
    static let failure: Int32 = 1
    /// 자동 종료(마지막 명령 뒤 120초)
    static let timeout: Int32 = 2
    /// 긴급 키 ⌃⌥⌘B
    static let hotkey: Int32 = 3
    /// 시작 인자 오류 (sysexits.h EX_USAGE)
    static let usage: Int32 = 64

    /// 신호로 끝날 때는 셸 관례대로 128 + 신호 번호(SIGINT 130, SIGTERM 143)
    static func signal(_ number: Int32) -> Int32 { 128 + number }
}
