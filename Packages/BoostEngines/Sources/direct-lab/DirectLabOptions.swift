import BoostEngines
import LabSupport

/// direct-lab 시작 인자 (#34)
///
///     direct-lab --stage 1|2|3 [--out <폴더>]
///     direct-lab release-check [--rounds N] [--out <폴더>]
enum DirectInvocation: Equatable {
    case run(DirectLabOptions)
    /// 확인 1을 자동으로 도는 명령(Refs #88). 단계 ③ 규칙으로 고정이라 `--stage`를 받지 않는다.
    case releaseCheck(ReleaseCheckOptions)
    case help
}

/// `release-check` 인자
struct ReleaseCheckOptions: Equatable {
    static let defaultRounds = 3
    static let roundRange = 1...10

    var rounds: Int = defaultRounds
    /// nil이면 ~/bright-data/direct-lab/release-check-<yyyyMMdd-HHmmss>/
    var outputFolder: String?
}

struct DirectLabOptions: Equatable {
    var stage: LabStage
    /// nil이면 ~/bright-data/direct-lab/<YYYYMMDD-HHMMSS>/
    var outputFolder: String?
}

extension DirectInvocation {
    static let usage = """
        사용법:
          swift run direct-lab --stage 1|2|3 [--out <폴더>]
          swift run direct-lab release-check [--rounds N] [--out <폴더>]
        --stage: ① 레벨만 낮추기 / ② 레벨만 올리기 / ③ 상한을 먼저 쓰고 그다음 레벨 (필수, 실행 중 바꿀 수 없음)
        --out 기본값: ~/bright-data/direct-lab/<YYYYMMDD-HHMMSS>/
        release-check: 엔진이 macOS 값을 써 둔 상태가 흔들기 뒤와 같은지 자동으로 확인한다(단계 ③ 규칙, 명령 입력 없음)
          --rounds: 1–10, 기본 3
          --out 기본값: ~/bright-data/direct-lab/release-check-<YYYYMMDD-HHMMSS>/
        """

    /// 모르는 인자, 값이 빠지거나 틀린 인자, 같은 인자를 두 번 준 경우, `--stage`가 없는 경우는 거부한다.
    static func parse(_ arguments: [String]) -> Result<DirectInvocation, UsageError> {
        if arguments.contains("--help") || arguments.contains("-h") {
            return .success(.help)
        }
        if arguments.first == "release-check" {
            return parseReleaseCheck(Array(arguments.dropFirst()))
        }
        var stage: LabStage?
        var outputFolder: String?
        var seen: Set<String> = []
        var index = 0
        while index < arguments.count {
            let name = arguments[index]
            guard ["--stage", "--out"].contains(name) else {
                return .failure(UsageError(description: "모르는 인자: \(name)"))
            }
            guard index + 1 < arguments.count else {
                return .failure(UsageError(description: "\(name) 뒤에 값이 필요하다"))
            }
            guard seen.insert(name).inserted else {
                return .failure(UsageError(description: "같은 인자를 두 번 줬다: \(name)"))
            }
            let value = arguments[index + 1]
            if name == "--stage" {
                guard let number = Int(value), let parsed = LabStage(rawValue: number) else {
                    return .failure(UsageError(description: "--stage의 값이 틀렸다: \(value) (1, 2, 3 중 하나)"))
                }
                stage = parsed
            } else {
                outputFolder = value
            }
            index += 2
        }
        guard let stage else { return .failure(UsageError(description: "--stage 1|2|3이 필요하다")) }
        return .success(.run(DirectLabOptions(stage: stage, outputFolder: outputFolder)))
    }

    /// `release-check` 뒤의 인자. 모르는 인자, 값이 빠지거나 틀린 인자, 같은 인자 두 번, `--stage`는 거부한다.
    static func parseReleaseCheck(_ arguments: [String]) -> Result<DirectInvocation, UsageError> {
        var options = ReleaseCheckOptions()
        var seen: Set<String> = []
        var index = 0
        while index < arguments.count {
            let name = arguments[index]
            if name == "--stage" {
                return .failure(UsageError(description: "release-check는 --stage를 받지 않는다(단계 ③ 규칙으로 고정)"))
            }
            guard ["--rounds", "--out"].contains(name) else {
                return .failure(UsageError(description: "모르는 인자: \(name)"))
            }
            guard index + 1 < arguments.count else {
                return .failure(UsageError(description: "\(name) 뒤에 값이 필요하다"))
            }
            guard seen.insert(name).inserted else {
                return .failure(UsageError(description: "같은 인자를 두 번 줬다: \(name)"))
            }
            let value = arguments[index + 1]
            if name == "--rounds" {
                guard let number = Int(value), ReleaseCheckOptions.roundRange.contains(number) else {
                    let range = ReleaseCheckOptions.roundRange
                    return .failure(UsageError(description: "--rounds의 값이 틀렸다: \(value) (\(range.lowerBound)–\(range.upperBound))"))
                }
                options.rounds = number
            } else {
                options.outputFolder = value
            }
            index += 2
        }
        return .success(.releaseCheck(options))
    }
}
