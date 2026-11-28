/// `probe ramp-suite [--app <앱 경로>]`의 인자 풀이. 순수 함수라 시험한다. (#88)
struct RampSuiteArguments: Equatable, Sendable {
    /// 없으면 번들 ID로 찾는다.
    let appPath: String?

    struct Failure: Error, Equatable {
        let message: String
    }

    /// `arguments`는 `ramp-suite` 낱말 뒤의 것이다. 없거나 `--app <경로>` 하나만 받는다.
    static func parse(_ arguments: [String]) -> Result<RampSuiteArguments, Failure> {
        let usage = "사용법: probe ramp-suite [--app <앱 경로>]"
        switch arguments.count {
        case 0:
            return .success(RampSuiteArguments(appPath: nil))
        case 2 where arguments[0] == "--app" && !arguments[1].isEmpty && !arguments[1].hasPrefix("--"):
            return .success(RampSuiteArguments(appPath: arguments[1]))
        default:
            return .failure(Failure(message: usage))
        }
    }
}
