import BoostEngines
import Foundation
import LabSupport
import SystemBridge

/// `release-check`의 단계. 이름은 samples.csv의 `phase` 열과 events.csv의 단계 줄에 그대로 쓴다. (Refs #88)
enum ReleasePhase: String, CaseIterable, Sendable {
    /// 시작 준비(앱 끄기, 같은 값 다시 쓰기 확인, 슬라이더 1.0)
    case prepare
    /// 기준 값 B 재기(0.5초 동안 안 바뀐 값)
    case baseline
    /// 아무것도 쓰지 않은 상태에서 슬라이더 15/16
    case controlDown = "control_down"
    /// 슬라이더 1.0
    case controlUp = "control_up"
    /// cap → level을 B × 1.2로 쓴다
    case boost
    /// level → cap을 B로 쓴다
    case writeBack = "write_back"
    /// 아무것도 안 한다(3초)
    case hold
    /// 써 둔 상태에서 슬라이더 15/16
    case testDown = "test_down"
    /// 슬라이더 1.0
    case testUp = "test_up"
    /// 바퀴 사이(2초)
    case between
    /// 흔들기(restore)
    case restore
    /// 끝내기(슬라이더 되돌리기, 앱 다시 켜기)
    case finish

    /// 슬라이더를 `setSmoothly`로 바꾸는 단계. 이 동안은 4ms마다 읽는다.
    var isRamp: Bool {
        switch self {
        case .controlDown, .controlUp, .testDown, .testUp: true
        default: false
        }
    }
}

/// 부스트 단계에서 쓸 값. 1.2배가 규칙에 걸려 낮췄으면 `notes`에 적는다.
struct BoostTargets: Equatable, Sendable {
    var cap: Double
    var level: Double
    var notes: [String]
}

/// `release-check`의 시간과 값. 기다림 시간은 지시서(§2, §3, §6) 값이고, 제한 시간·여유는 Claude가 정했다.
enum ReleaseCheckPlan {
    static let downSlider: Float = 15.0 / 16
    static let topSlider: Float = 1

    static let rampSeconds: TimeInterval = 1
    static let boostSeconds: TimeInterval = 2
    static let holdSeconds: TimeInterval = 3
    static let betweenSeconds: TimeInterval = 2
    static let appQuitTimeout: TimeInterval = 5
    /// 앱이 꺼진 뒤 앱의 되돌리기 흔들기를 기다린다.
    static let appSettleSeconds: TimeInterval = 3
    static let sliderSettleSeconds: TimeInterval = 1
    static let finishSettleSeconds: TimeInterval = 1
    /// 쓰기 전·기준 값 재기 전에 값이 그대로여야 하는 시간. direct-lab과 같다.
    static let stableSeconds = DirectSession.stableSeconds
    /// 안정을 이만큼 기다려도 안 되면 실패로 끝낸다(Claude가 정함).
    static let stableTimeout: TimeInterval = 5
    /// 앱을 다시 켤 때 완료 알림을 기다리는 시간(Claude가 정함)
    static let relaunchTimeout: TimeInterval = 5

    static let boostFactor = 1.2
    static let fastSampleSeconds: TimeInterval = 0.004
    static let slowSampleSeconds: TimeInterval = 0.05
    /// 다시 읽기·control_up·restore 확인의 일치 기준. direct-lab과 같다.
    static let toleranceNits = DirectSession.toleranceNits

    /// 바퀴 하나에 걸리는 대략의 시간(쓰기 안정 대기, DisplayBrightnessCap 읽기 포함)
    static let secondsPerRound = 13
    /// 예상 시간보다 이만큼 더 걸리면 멈추고 되돌린다(Claude가 정함).
    static let watchdogMarginSeconds: TimeInterval = 60

    static let appBundleID = "io.github.seungheon8086.AlwaysBrightDisplay"

    enum TargetError: Error, Equatable, CustomStringConvertible {
        /// 규칙 안에서 원래 값보다 올릴 수 없다.
        case noRoom(FramebufferKey, original: Double, limit: Double)

        var description: String {
            switch self {
            case .noRoom(let key, let original, let limit):
                "\(DirectEventRow.keyName(key))을 올릴 여지가 없다: 원래 \(twoDecimals(original))nit, 규칙 한계 \(twoDecimals(limit))nit"
            }
        }
    }

    /// 부스트 값: cap은 B.cap × 1.2, level은 B.level × 1.2.
    /// 규칙에 걸리면 규칙 안의 가장 큰 값으로 낮춘다. cap은 원래 값 × 1.25, 1000, `DisplayBrightnessCap` 이하이고,
    /// level은 원래 값 × 1.25, 1000, 그리고 새 cap 이하다(level ≤ cap). 원래 값보다 올릴 수 없으면 실패다.
    /// 두 값은 16.16 눈금으로 내림한다. 프레임버퍼가 16.16으로 저장하므로, 눈금 위 값은 쓴 그대로 다시 읽히고
    /// level ≤ (다시 읽은) cap 검사가 반올림 차이로 걸리지 않는다(첫 실행 20261130-020138에서 B = 599.99993896일 때 걸림).
    /// 400 아래 같은 다른 규칙은 쓰기 때 `DirectWriteRules`가 그대로 검사한다.
    static func boostTargets(level: Double, cap: Double, displayBrightnessCap: Double) -> Result<BoostTargets, TargetError> {
        var notes: [String] = []
        let step = 1 + DirectWriteRules.maxRelativeStep

        let capWanted = cap * boostFactor
        let capLimit = min(cap * step, DirectWriteRules.maxNits, displayBrightnessCap)
        let capClamped = min(capWanted, capLimit)
        let capTarget = floorToFixedPoint(capClamped)
        guard capTarget > cap else { return .failure(.noRoom(.cap, original: cap, limit: capLimit)) }
        if capTarget < floorToFixedPoint(capWanted) {  // 눈금 내림만으로 생긴 차이는 낮춤이 아니다
            notes.append("cap 1.2배 \(twoDecimals(capWanted))nit가 규칙에 걸려 \(twoDecimals(capTarget))nit로 낮춤 "
                + "(원래 값 × 1.25 = \(twoDecimals(cap * step)), 1000, DisplayBrightnessCap \(twoDecimals(displayBrightnessCap)) 중 작은 값)")
        }

        let levelWanted = level * boostFactor
        let levelLimit = min(level * step, DirectWriteRules.maxNits, capTarget)
        let levelClamped = min(levelWanted, levelLimit)
        let levelTarget = floorToFixedPoint(levelClamped)
        guard levelTarget > level else { return .failure(.noRoom(.level, original: level, limit: levelLimit)) }
        if levelTarget < floorToFixedPoint(levelWanted) {
            notes.append("level 1.2배 \(twoDecimals(levelWanted))nit가 규칙에 걸려 \(twoDecimals(levelTarget))nit로 낮춤 "
                + "(원래 값 × 1.25 = \(twoDecimals(level * step)), 1000, 부스트 cap \(twoDecimals(capTarget)) 중 작은 값)")
        }
        return .success(BoostTargets(cap: capTarget, level: levelTarget, notes: notes))
    }

    /// 16.16 고정소수 눈금으로 내림한다(nit × 65536을 정수로 내림). 눈금 위 값은 그대로다.
    /// 내림이라 규칙의 위 한계(원래 값 × 1.25, 1000, `DisplayBrightnessCap`, cap)를 넘지 않는다.
    static func floorToFixedPoint(_ nits: Double) -> Double {
        (nits * FixedPoint1616.scale).rounded(.down) / FixedPoint1616.scale
    }

    /// 시작할 때 보여 주는 대략의 시간(초)
    static func estimatedSeconds(rounds: Int, appRunning: Bool) -> Int {
        let app = appRunning ? Int(appSettleSeconds) + 1 : 0
        let start = Int(sliderSettleSeconds) + 1  // 슬라이더 1.0, 기준 값
        let between = max(rounds - 1, 0) * Int(betweenSeconds)
        let finish = Int(finishSettleSeconds) + 1
        return app + start + rounds * secondsPerRound + between + finish
    }

    /// `<home>/bright-data/direct-lab/release-check-<yyyyMMdd-HHmmss>/`
    static func defaultFolder(home: URL, now: Date) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return home.appendingPathComponent("bright-data/direct-lab/release-check-\(formatter.string(from: now))", isDirectory: true)
    }
}

/// 소수 둘째 자리까지 쓴다(요약과 안내 글).
func twoDecimals(_ value: Double) -> String {
    String(format: "%.2f", value)
}

/// 시작 전 CoreBrightness 확인: `DisplayBrightnessCap`은 꼭 있어야 하고, 자동 밝기가 켜져 있으면 끝낸다. 못 읽으면 경고만 한다.
enum ReleaseStartupCheck {
    struct Passed: Equatable {
        var displayBrightnessCap: Double
        var warnings: [String]
    }

    struct Failure: Error, Equatable, CustomStringConvertible {
        let description: String
    }

    static func evaluate(_ result: Result<CoreBrightnessStatus, DisplayBrightnessCapError>) -> Result<Passed, Failure> {
        let status: CoreBrightnessStatus
        switch result {
        case .failure(let error): return .failure(Failure(description: "CoreBrightness 상태를 읽을 수 없다: \(error)"))
        case .success(let value): status = value
        }
        guard let cap = status.displayBrightnessCap else {
            return .failure(Failure(description: "DisplayBrightnessCap을 읽을 수 없다"))
        }
        switch status.autoBrightnessEnabled {
        case true?:
            return .failure(Failure(description: "자동 밝기가 켜져 있다. 시스템 설정 > 디스플레이에서 자동 밝기를 꺼 주세요"))
        case false?:
            return .success(Passed(displayBrightnessCap: cap, warnings: []))
        case nil:
            return .success(Passed(displayBrightnessCap: cap, warnings: ["자동 밝기 상태를 읽지 못했다. 꺼져 있는지 직접 확인해 주세요(그대로 진행)"]))
        }
    }
}

/// samples.csv 한 줄
struct ReleaseSampleRow: Equatable {
    static let columns = ["t_ms", "wall", "round", "phase", "level", "cap", "slider", "brightness_scale"]

    /// 시작부터 흐른 시간(ms, 단조 시계)
    var tMs: Double
    var wall: Date
    /// 바퀴 번호(1부터). 바퀴 밖이면 빈 칸
    var round: Int?
    var phase: ReleasePhase
    var level: Double?
    var cap: Double?
    var slider: Float?
    var brightnessScale: Double?

    func line(formatter: TimestampFormatter) -> String {
        csvLine([
            String(format: "%.3f", tMs),
            formatter.string(from: wall),
            round.map(String.init) ?? "",
            phase.rawValue,
            DirectEventRow.number(level),
            DirectEventRow.number(cap),
            DirectEventRow.number(slider.map { Double($0) }),
            brightnessScale.map(Self.integerOrPlain) ?? "",
        ])
    }

    /// `Brightness_Scale`은 정수라서 정수면 소수점 없이 쓴다.
    static func integerOrPlain(_ value: Double) -> String {
        if value.isFinite, value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return "\(value)"
    }
}
