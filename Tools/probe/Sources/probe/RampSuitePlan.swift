import Foundation

// `probe ramp-suite`의 여섯 기록. 계획의 표를 그대로 옮겼다. (#88)

struct RampSuiteRecording: Equatable, Sendable {
    let number: Int
    /// 예: `가-아래`
    let name: String
    let appRunning: Bool
    /// 스크립트를 시작하기 전에 맞춰 둘 칸. 16 넘으면 부스트(앱이 켜져 있어야 한다).
    let startSlot: Int
    let actions: [RampScriptAction]

    var warmupCount: Int {
        actions.filter { if case .warmup = $0 { true } else { false } }.count
    }

    var script: [RampScriptEvent] { RampScript.expand(actions) }

    /// 기록을 시작하고 이만큼(ms) 뒤에 스크립트를 시작한다.
    static let scriptStartDelayMs: Double = 1000
    /// 스크립트가 끝난 뒤 더 기록하는 시간(ms).
    static let tailMs: Double = 2000

    /// 기록 시간(초): 시작 지연 + 스크립트 길이 + 꼬리를 올림한다.
    var recordSeconds: Int {
        Int(((Self.scriptStartDelayMs + RampScript.durationMs(script) + Self.tailMs) / 1000).rounded(.up))
    }

    /// 0–100% 안에서만 도는 기록이면 true. 앱을 켠 채 부스트로 새지 않게 하는 조건이다.
    var staysWithinNativeRange: Bool {
        let slots = [startSlot] + RampGrid.slotsAfterEachAction(start: startSlot, actions: actions)
        return slots.allSatisfy { (0...RampGrid.stepsPerRange).contains($0) }
    }
}

enum RampSuitePlan {
    private static func singles(_ key: RampKey, _ count: Int) -> [RampScriptAction] {
        Array(repeating: .single(key), count: count)
    }

    /// 누르고 있기 반복 수: 눌림 1 + 반복 6 = 7칸, 약 0.7초.
    private static let holdRepeats = 6

    private static func lowerAndUpper(first: RampKey, second: RampKey) -> [RampScriptAction] {
        [.warmup(.up), .warmup(.down)] + singles(.up, 3) + singles(.down, 3)
            + [.hold(first, repeats: holdRepeats), .hold(second, repeats: holdRepeats)]
    }

    /// 4/16에서: 4 → 7 → 11 → 4칸. 앱 켠 채여도 100%를 넘지 않는다.
    static let lowActions = lowerAndUpper(first: .up, second: .down)
    /// 12/16에서: 12 → 15 → 12 → 5 → 12칸.
    static let highActions = lowerAndUpper(first: .down, second: .up)
    /// 125%에서: 125 → 143.75 → 125 → 168.75 → 125%.
    static let boostActions = lowActions
    /// 16/16에서 경계를 오르내리고, 87.5%에서 시작한 누르고 있기가 경계를 넘어 131.25%까지 갔다가 돌아온다.
    static let edgeActions: [RampScriptAction] = [.warmup(.down), .warmup(.up)]
        + [.up, .down, .down, .up, .up, .down, .down, .down].map { .single($0) }
        + [.hold(.up, repeats: holdRepeats), .hold(.down, repeats: holdRepeats)]

    static let recordings: [RampSuiteRecording] = [
        RampSuiteRecording(number: 1, name: "가-아래", appRunning: false, startSlot: 4, actions: lowActions),
        RampSuiteRecording(number: 2, name: "가-위", appRunning: false, startSlot: 12, actions: highActions),
        RampSuiteRecording(number: 3, name: "나-아래", appRunning: true, startSlot: 4, actions: lowActions),
        RampSuiteRecording(number: 4, name: "나-위", appRunning: true, startSlot: 12, actions: highActions),
        RampSuiteRecording(number: 5, name: "다-부스트", appRunning: true, startSlot: 20, actions: boostActions),
        RampSuiteRecording(number: 6, name: "라-경계", appRunning: true, startSlot: 16, actions: edgeActions),
    ]
}
