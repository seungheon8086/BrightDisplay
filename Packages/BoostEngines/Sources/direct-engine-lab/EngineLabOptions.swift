import LabSupport

/// direct-engine-lab 시작 인자 (#46)
///
///     direct-engine-lab --native-max <nit> [--follow-auto-brightness] [--hdr-policy <back-off|stay>] [--skip-headroom-check] [--out <폴더>]
enum EngineLabInvocation: Equatable {
    case run(EngineLabOptions)
    case help
}

struct EngineLabOptions: Equatable {
    /// `DirectEngineConfiguration.nativeMaxNits`(N100). 범위 검사는 엔진 `probe()`가 한다.
    var nativeMaxNits: Double
    /// `DirectEngineConfiguration.followsSystemAutoBrightness`
    var followsAutoBrightness = false
    /// `--skip-headroom-check`를 주면 false. `DirectEngineConfiguration.checksHeadroomAgreement`. 시험용(#102 SDR 프리셋)이다.
    var checksHeadroomAgreement = true
    /// `--hdr-policy`. 기본은 지금 앱 동작(back-off)이다. stay는 #102 시험용이다.
    var hdrPolicy: HDRPolicyChoice = .backOff
    /// nil이면 ~/bright-data/direct-engine-lab/<YYYYMMDD-HHMMSS>/
    var outputFolder: String?
}

extension EngineLabInvocation {
    static let usage = """
        사용법:
          swift run direct-engine-lab --native-max <nit> [--follow-auto-brightness] [--hdr-policy <back-off|stay>] [--skip-headroom-check] [--out <폴더>]
        --native-max: N100(슬라이더 맨 위의 SDR 흰색 nit). 필수. 범위 검사는 엔진 probe()가 한다
        --follow-auto-brightness: macOS 자동 밝기가 켜져 있어도 부스트한다(기본: 끔)
        --skip-headroom-check: NSScreen·CoreBrightness headroom 일치 확인(D2)을 끄고 NSScreen 값만 쓴다(#102 SDR 프리셋 시험용, 앱은 쓰지 않음)
        --hdr-policy: back-off(기본, HDR이 보이면 물러남) 또는 stay(HDR이 보여도 물러나지 않음, #102 시험용이고 앱 동작과 다름)
        --out 기본값: ~/bright-data/direct-engine-lab/<YYYYMMDD-HHMMSS>/
        """

    /// 모르는 인자, 값이 빠지거나 숫자가 아닌 값, 같은 인자를 두 번 준 경우, `--native-max`가 없는 경우는 거부한다.
    /// `--hdr-policy`의 값은 `back-off`, `stay` 그대로(소문자)만 받는다.
    /// 숫자는 Swift `Double(String)`이 읽는 대로 받는다(nan, inf 포함). 범위 밖이면 probe()가 사용 불가를 돌려준다.
    static func parse(_ arguments: [String]) -> Result<EngineLabInvocation, UsageError> {
        if arguments.contains("--help") || arguments.contains("-h") {
            return .success(.help)
        }
        var nativeMax: Double?
        var follows = false
        var outputFolder: String?
        var hdrPolicy = HDRPolicyChoice.backOff
        var checksHeadroom = true
        var seen: Set<String> = []
        var index = 0
        while index < arguments.count {
            let name = arguments[index]
            guard ["--native-max", "--follow-auto-brightness", "--skip-headroom-check", "--hdr-policy", "--out"].contains(name) else {
                return .failure(UsageError(description: "모르는 인자: \(name)"))
            }
            guard seen.insert(name).inserted else {
                return .failure(UsageError(description: "같은 인자를 두 번 줬다: \(name)"))
            }
            if name == "--follow-auto-brightness" || name == "--skip-headroom-check" {
                if name == "--skip-headroom-check" { checksHeadroom = false } else { follows = true }
                index += 1
                continue
            }
            guard index + 1 < arguments.count else {
                return .failure(UsageError(description: "\(name) 뒤에 값이 필요하다"))
            }
            let value = arguments[index + 1]
            if name == "--native-max" {
                guard let number = Double(value) else {
                    return .failure(UsageError(description: "--native-max의 값을 숫자로 읽을 수 없다: \(value)"))
                }
                nativeMax = number
            } else if name == "--hdr-policy" {
                guard let choice = HDRPolicyChoice(rawValue: value) else {
                    let allowed = HDRPolicyChoice.allCases.map(\.rawValue).joined(separator: ", ")
                    return .failure(UsageError(description: "--hdr-policy의 값은 \(allowed) 중 하나여야 한다: \(value)"))
                }
                hdrPolicy = choice
            } else {
                outputFolder = value
            }
            index += 2
        }
        guard let nativeMax else { return .failure(UsageError(description: "--native-max <nit>가 필요하다")) }
        return .success(.run(EngineLabOptions(
            nativeMaxNits: nativeMax, followsAutoBrightness: follows, checksHeadroomAgreement: checksHeadroom, hdrPolicy: hdrPolicy,
            outputFolder: outputFolder
        )))
    }
}
