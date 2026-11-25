import LabSupport
import SystemBridge

/// key-lab 시작 인자 (R6 B)
///
///     key-lab [--swallow none|up|down|all] [--out <폴더>]
enum KeyLabInvocation: Equatable {
    case run(KeyLabOptions)
    case help
}

/// 어떤 밝기 키를 삼킬지. 일반 키와 세밀 키(Option+Shift)를 같게 다룬다.
enum SwallowMode: String, Equatable, CaseIterable {
    /// 모두 넘긴다(기본). 탭은 능동이지만 아무것도 삼키지 않는다.
    case none
    case up
    case down
    case all

    /// 이 방향의 밝기 키를 삼키는가
    func swallows(_ direction: BrightnessKeyDirection) -> Bool {
        switch self {
        case .none: false
        case .up: direction == .up
        case .down: direction == .down
        case .all: true
        }
    }
}

struct KeyLabOptions: Equatable {
    var swallow: SwallowMode = .none
    /// nil이면 ~/bright-data/key-lab/<YYYYMMDD-HHMMSS>/
    var outputFolder: String?
}

extension KeyLabInvocation {
    static let usage = """
        사용법:
          swift run key-lab [--swallow none|up|down|all] [--out <폴더>]
        --swallow: 삼킬 밝기 키(기본 none: 모두 macOS에 넘김). none이 아니면 시작 전에 Enter로 확인한다
        --out 기본값: ~/bright-data/key-lab/<YYYYMMDD-HHMMSS>/
        손쉬운 사용 권한이 필요하다. swift run으로 띄우면 터미널 앱의 권한을 쓴다.
        """

    /// 모르는 인자, 값이 빠진 경우, 같은 인자를 두 번 준 경우, `--swallow`의 모르는 값은 거부한다.
    static func parse(_ arguments: [String]) -> Result<KeyLabInvocation, UsageError> {
        if arguments.contains("--help") || arguments.contains("-h") {
            return .success(.help)
        }
        var options = KeyLabOptions()
        var seen: Set<String> = []
        var index = 0
        while index < arguments.count {
            let name = arguments[index]
            guard ["--swallow", "--out"].contains(name) else {
                return .failure(UsageError(description: "모르는 인자: \(name)"))
            }
            guard seen.insert(name).inserted else {
                return .failure(UsageError(description: "같은 인자를 두 번 줬다: \(name)"))
            }
            guard index + 1 < arguments.count else {
                return .failure(UsageError(description: "\(name) 뒤에 값이 필요하다"))
            }
            let value = arguments[index + 1]
            if name == "--swallow" {
                guard let mode = SwallowMode(rawValue: value) else {
                    let names = SwallowMode.allCases.map(\.rawValue).joined(separator: ", ")
                    return .failure(UsageError(description: "--swallow 값은 \(names) 중 하나다: \(value)"))
                }
                options.swallow = mode
            } else {
                options.outputFolder = value
            }
            index += 2
        }
        return .success(.run(options))
    }
}
