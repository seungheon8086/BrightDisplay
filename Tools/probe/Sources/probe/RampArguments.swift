/// `probe ramp [초]`의 인자 풀이. 순수 함수라 시험한다. (#88)
struct RampArguments: Equatable, Sendable {
    static let defaultSeconds = 30
    static let allowedSeconds = 5...120

    let seconds: Int

    struct Failure: Error, Equatable {
        let message: String
    }

    /// `arguments`는 `ramp` 낱말 뒤의 것이다. 없으면 30초, 하나면 5–120 정수. 나머지는 거부한다.
    static func parse(_ arguments: [String]) -> Result<RampArguments, Failure> {
        let usage = "ramp [초]의 초는 \(allowedSeconds.lowerBound)–\(allowedSeconds.upperBound) 사이 정수(기본 \(defaultSeconds))"
        switch arguments.count {
        case 0:
            return .success(RampArguments(seconds: defaultSeconds))
        case 1:
            guard let seconds = Int(arguments[0]), allowedSeconds.contains(seconds) else {
                return .failure(Failure(message: usage))
            }
            return .success(RampArguments(seconds: seconds))
        default:
            return .failure(Failure(message: usage))
        }
    }
}
