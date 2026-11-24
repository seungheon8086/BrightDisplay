import BoostEngines
import LabSupport

/// direct-lab 시작 인자 (#34)
///
///     direct-lab --stage 1|2|3 [--out <폴더>]
enum DirectInvocation: Equatable {
    case run(DirectLabOptions)
    case help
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
        --stage: ① 레벨만 낮추기 / ② 레벨만 올리기 / ③ 상한을 먼저 쓰고 그다음 레벨 (필수, 실행 중 바꿀 수 없음)
        --out 기본값: ~/bright-data/direct-lab/<YYYYMMDD-HHMMSS>/
        """

    /// 모르는 인자, 값이 빠지거나 틀린 인자, 같은 인자를 두 번 준 경우, `--stage`가 없는 경우는 거부한다.
    static func parse(_ arguments: [String]) -> Result<DirectInvocation, UsageError> {
        if arguments.contains("--help") || arguments.contains("-h") {
            return .success(.help)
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
}
