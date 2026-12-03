import LabSupport

/// direct-engine-lab 시작 인자 (#46)
///
///     direct-engine-lab --native-max <nit> [--follow-auto-brightness] [--hdr-policy <back-off|stay>] [--skip-headroom-check] [--switch-preset] [--pretend-model <식별자>] [--out <폴더>]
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
    /// `--hdr-policy`. 기본은 지금 앱 동작(back-off)이다. stay는 #102 시험용이다. XDR 프리셋의 정책만 바꾼다(SDR 프리셋은 늘 stay).
    var hdrPolicy: HDRPolicyChoice = .backOff
    /// `--switch-preset`를 주면 true. `DirectEngineConfiguration.switchesPresetWhileBoosting`(#104). 저장소는 메모리뿐이다.
    var switchesPreset = false
    /// `--pretend-model <식별자>`를 주면 그 값. 엔진이 읽는 기종 식별자만 덮어쓴다(이 Mac에서 "모르는 기종" 길을 돌리는 시험용). 앱에는 없다.
    var pretendModel: String?
    /// nil이면 ~/bright-data/direct-engine-lab/<YYYYMMDD-HHMMSS>/
    var outputFolder: String?
}

extension EngineLabInvocation {
    static let usage = """
        사용법:
          swift run direct-engine-lab --native-max <nit> [--follow-auto-brightness] [--hdr-policy <back-off|stay>] [--skip-headroom-check] [--switch-preset] [--pretend-model <식별자>] [--out <폴더>]
        --native-max: N100(슬라이더 맨 위의 SDR 흰색 nit). 필수. 범위 검사는 엔진 probe()가 한다
        --follow-auto-brightness: macOS 자동 밝기가 켜져 있어도 부스트한다(기본: 끔)
        --skip-headroom-check: NSScreen·CoreBrightness headroom 일치 확인(D2)을 끄고 NSScreen 값만 쓴다(#102 SDR 프리셋 시험용, 앱은 쓰지 않음)
        --hdr-policy: back-off(기본, HDR이 보이면 물러남) 또는 stay(HDR이 보여도 물러나지 않음, #102 시험용이고 앱 동작과 다름).
          XDR 프리셋(와 프리셋을 모를 때)의 정책만 바꾼다. SDR 프리셋(P3-500)과 그 밖의 프리셋은 늘 stay다
        --switch-preset: 부스트를 켤 때 XDR 프리셋을 SDR 프리셋(이 Mac에서는 P3-500)으로 바꾸고 끌 때 되돌린다(#104). 원래 프리셋 ID는 메모리에만 적어 둔다.
          lab이 죽으면 되돌리지 않으니, 그때는 `swift run probe preset set <XDR 프리셋 ID>`로 직접 되돌린다(ID는 시작할 때 보여 주고, `swift run probe preset list`로도 본다)
        --pretend-model: 엔진이 읽는 기종 식별자를 이 값으로 덮어쓴다(예: Mac17,6). 기종 지원 수준 판정 시험용이다.
          진짜 기종은 시작 출력에 따로 나온다. 프리셋 짝 찾기와 나머지 probe 검사는 이 Mac 그대로 돈다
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
        var switchesPreset = false
        var pretendModel: String?
        var seen: Set<String> = []
        var index = 0
        while index < arguments.count {
            let name = arguments[index]
            guard ["--native-max", "--follow-auto-brightness", "--skip-headroom-check", "--switch-preset", "--hdr-policy", "--pretend-model", "--out"].contains(name) else {
                return .failure(UsageError(description: "모르는 인자: \(name)"))
            }
            guard seen.insert(name).inserted else {
                return .failure(UsageError(description: "같은 인자를 두 번 줬다: \(name)"))
            }
            if name == "--follow-auto-brightness" || name == "--skip-headroom-check" || name == "--switch-preset" {
                switch name {
                case "--skip-headroom-check": checksHeadroom = false
                case "--switch-preset": switchesPreset = true
                default: follows = true
                }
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
            } else if name == "--pretend-model" {
                pretendModel = value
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
            switchesPreset: switchesPreset, pretendModel: pretendModel, outputFolder: outputFolder
        )))
    }
}
