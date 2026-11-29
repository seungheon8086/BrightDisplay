import Foundation

// `probe ramp-suite`가 누르는 키의 스크립트. 동작 목록을 (시각, 사건) 목록으로 펼치는 순수 함수와 칸 계산. (#88)
// 간격은 `docs/research/brightness-keys.md` §5.3에서 잰 값을 흉내 낸 것이다(첫 반복 약 500ms, 그다음 약 33ms).

/// 스크립트의 동작 하나. `warmup`은 기록 맨 앞의 준비 누름(분석에서 첫 headroom 변화를 뺄 수 있게 이름을 따로 둔다).
enum RampScriptAction: Equatable, Sendable {
    /// 한 번 누름, 이름만 `warmup`.
    case warmup(RampKey)
    /// 한 번 누름: 눌림 → 80ms 뒤 뗌.
    case single(RampKey)
    /// 누르고 있기: 눌림(반복 0) → 500ms 뒤 첫 반복 → 33ms마다 반복. 반복은 모두 `repeats`번. 시간이 아니라 횟수로 정한다.
    case hold(RampKey, repeats: Int)

    var key: RampKey {
        switch self {
        case .warmup(let key), .single(let key), .hold(let key, _): key
        }
    }

    var label: String {
        switch self {
        case .warmup: "warmup"
        case .single: "single"
        case .hold: "hold"
        }
    }
}

/// 보낼 사건 하나. `offsetMs`는 스크립트 시작 기준이다.
struct RampScriptEvent: Equatable, Sendable {
    let offsetMs: Double
    let key: RampKey
    let state: RampKeyState
    let isRepeat: Bool
    /// `warmup`, `single`, `hold`, `normalize`
    let label: String
}

enum RampScript {
    /// 한 번 누름에서 눌림과 뗌 사이(ms).
    static let singlePressMs: Double = 80
    /// 누르고 있기에서 눌림과 첫 반복 사이(ms).
    static let firstRepeatMs: Double = 500
    /// 반복 사이(ms).
    static let repeatIntervalMs: Double = 33
    /// 마지막 반복과 뗌 사이(ms).
    static let releaseAfterLastRepeatMs: Double = 35
    /// 동작 사이 쉼(ms). 앞 동작의 마지막 사건(뗌)부터 다음 눌림까지.
    static let defaultPauseMs: Double = 2000
    /// 자리 맞추기에서 눌림과 다음 눌림 사이(ms).
    static let placementIntervalMs: Double = 120
    /// 자리 맞추기에서 0으로 보내려고 내림을 누르는 횟수. 슬라이더 16칸에 여유를 더한 값이다.
    static let zeroingPresses = 20
    /// 부스트 중이면 먼저 더 누르는 횟수(부스트 16단계에 여유).
    static let boostExtraPresses = 20

    /// 동작 목록을 시각 순서의 사건 목록으로 펼친다. 첫 동작의 눌림이 0ms다.
    static func expand(_ actions: [RampScriptAction], pauseMs: Double = defaultPauseMs) -> [RampScriptEvent] {
        var events: [RampScriptEvent] = []
        var cursor: Double = 0
        for action in actions {
            let start = cursor
            func event(_ offset: Double, _ state: RampKeyState, repeat isRepeat: Bool = false) -> RampScriptEvent {
                RampScriptEvent(offsetMs: offset, key: action.key, state: state, isRepeat: isRepeat, label: action.label)
            }
            switch action {
            case .warmup, .single:
                events.append(event(start, .down))
                events.append(event(start + singlePressMs, .up))
                cursor = start + singlePressMs
            case .hold(_, let repeats):
                events.append(event(start, .down))
                guard repeats > 0 else {
                    events.append(event(start + singlePressMs, .up))
                    cursor = start + singlePressMs
                    break
                }
                var last = start
                for index in 0..<repeats {
                    last = start + firstRepeatMs + repeatIntervalMs * Double(index)
                    events.append(event(last, .down, repeat: true))
                }
                events.append(event(last + releaseAfterLastRepeatMs, .up))
                cursor = last + releaseAfterLastRepeatMs
            }
            cursor += pauseMs
        }
        return events
    }

    /// 마지막 사건의 시각(ms). 사건이 없으면 0.
    static func durationMs(_ events: [RampScriptEvent]) -> Double {
        events.map(\.offsetMs).max() ?? 0
    }

    /// 한 키를 `count`번 누른다(눌림 시작 사이 `intervalMs`). 이름은 `normalize`.
    static func presses(_ key: RampKey, count: Int, startMs: Double = 0, intervalMs: Double = placementIntervalMs) -> [RampScriptEvent] {
        (0..<max(count, 0)).flatMap { index -> [RampScriptEvent] in
            let at = startMs + intervalMs * Double(index)
            return [
                RampScriptEvent(offsetMs: at, key: key, state: .down, isRepeat: false, label: "normalize"),
                RampScriptEvent(offsetMs: at + singlePressMs, key: key, state: .up, isRepeat: false, label: "normalize"),
            ]
        }
    }

    /// 자리 맞추기: 내림을 먼저 눌러 0으로 보내고(`zeroingPresses`번, 부스트 중이면 `boostExtraPresses`번 더), 올림을 `slot`번 누른다.
    static func placement(slot: Int, boosted: Bool) -> [RampScriptEvent] {
        let downs = zeroingPresses + (boosted ? boostExtraPresses : 0)
        let downEvents = presses(.down, count: downs)
        let upStart = Double(downs) * placementIntervalMs
        return downEvents + presses(.up, count: slot, startMs: upStart)
    }
}

/// 밝기 칸. 1칸 = macOS 슬라이더 1/16 = 6.25%. 0–16이 0–100%, 16–32가 부스트(100–200%)다.
enum RampGrid {
    static let stepsPerRange = 16
    static let sliderTolerance = 1e-3

    /// 동작 하나가 올리거나 내리는 칸 수: 한 번 누름 1, 누르고 있기는 눌림 1 + 반복 수.
    static func stepCount(_ action: RampScriptAction) -> Int {
        switch action {
        case .warmup, .single: 1
        case .hold(_, let repeats): 1 + max(repeats, 0)
        }
    }

    static func delta(_ action: RampScriptAction) -> Int {
        action.key == .up ? stepCount(action) : -stepCount(action)
    }

    /// 시작 칸에서 동작을 차례로 했을 때 동작마다 끝난 뒤의 칸. 0과 32로 자르지 않는다(넘으면 계획이 틀렸다는 뜻이라 드러내려고).
    static func slotsAfterEachAction(start: Int, actions: [RampScriptAction]) -> [Int] {
        var slot = start
        return actions.map { action in
            slot += delta(action)
            return slot
        }
    }

    static func percent(slot: Int) -> Double {
        Double(slot) * 100 / Double(stepsPerRange)
    }

    /// 칸에 기대하는 macOS 슬라이더 값. 부스트(16칸 넘음)에서는 슬라이더가 1.0에 머문다.
    static func expectedSlider(slot: Int) -> Double {
        slot >= stepsPerRange ? 1.0 : Double(max(slot, 0)) / Double(stepsPerRange)
    }

    static func sliderMatches(slot: Int, reading: Double) -> Bool {
        abs(reading - expectedSlider(slot: slot)) <= sliderTolerance
    }

    /// 슬라이더 값에 가장 가까운 k/16 칸(0–16). 1.0이면 16.
    static func nearestSlot(toSlider value: Double) -> Int {
        min(max(Int((value * Double(stepsPerRange)).rounded()), 0), stepsPerRange)
    }
}
