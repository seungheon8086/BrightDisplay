import Foundation

// `probe ramp-smooth`의 순서. 인자 풀이, 값 계산, 동작을 (시각, 호출) 목록으로 펼치는 순수 함수. (#88)
//
// 1차 시험(기록 `20261129-050314-smooth`)에서 `DisplayServicesSetBrightnessSmooth(display, x)`의 `x`는
// 목표 값이 아니라 **지금 값에 더하는 변화량**으로 나왔다(`docs/research/private-apis.md`).
// 그래서 `Set`은 절대값 k/16(0–16), `Smooth`는 부호 있는 변화량 d/16(−16…16, 0 제외)로 나눈다.

/// `probe ramp-smooth`의 인자 풀이. 인자는 없다.
struct RampSmoothArguments: Equatable, Sendable {
    struct Failure: Error, Equatable {
        let message: String
    }

    /// `arguments`는 `ramp-smooth` 낱말 뒤의 것이다. 비어 있어야 한다.
    static func parse(_ arguments: [String]) -> Result<RampSmoothArguments, Failure> {
        guard arguments.isEmpty else {
            return .failure(Failure(message: "사용법: probe ramp-smooth (인자 없음)"))
        }
        return .success(RampSmoothArguments())
    }
}

/// 부르는 함수. 둘 다 `(CGDirectDisplayID, Float) -> Int32`다.
enum RampSmoothFunction: String, Sendable {
    case set = "DisplayServicesSetBrightness"
    case smooth = "DisplayServicesSetBrightnessSmooth"

    /// 넘겨도 되는 float의 범위. `Set`은 슬라이더 위치(0–1), `Smooth`는 변화량(−1…1)이다.
    /// 쓰기 직전에 한 번 더 확인하는 데 쓴다.
    var allowedRange: ClosedRange<Float> {
        switch self {
        case .set: 0...1
        case .smooth: -1...1
        }
    }

    func allows(_ value: Float) -> Bool {
        value.isFinite && allowedRange.contains(value)
    }
}

/// `Set`에 쓰는 슬라이더 위치. 모두 k/16 칸이다(k는 0–16).
struct RampSmoothSlot: Equatable, Sendable {
    static let stepsPerRange = RampGrid.stepsPerRange

    /// 0–16. 범위 밖이면 만들 수 없다.
    let k: Int

    init?(_ k: Int) {
        guard (0...Self.stepsPerRange).contains(k) else { return nil }
        self.k = k
    }

    /// 슬라이더 값(0–1). k/16은 2의 거듭제곱 분모라 Float로 정확히 나타난다.
    var value: Float { Float(k) / Float(Self.stepsPerRange) }

    var text: String { "\(k)/\(Self.stepsPerRange)" }
}

/// `Smooth`에 넘기는 변화량. d/16이고 d는 −16…16, 0은 쓰지 않는다.
struct RampSmoothDelta: Equatable, Sendable {
    /// −16…16, 0 제외. 범위 밖이거나 0이면 만들 수 없다.
    let d: Int

    init?(_ d: Int) {
        guard d != 0, (-RampGrid.stepsPerRange...RampGrid.stepsPerRange).contains(d) else { return nil }
        self.d = d
    }

    /// 넘기는 float. d/16도 Float로 정확하다.
    var value: Float { Float(d) / Float(RampGrid.stepsPerRange) }

    var text: String { "\(d > 0 ? "+" : "")\(d)/\(RampGrid.stepsPerRange)" }
}

/// 부르는 일 하나: 함수와 넘기는 값.
enum RampSmoothCommand: Equatable, Sendable {
    /// 슬라이더를 이 칸으로.
    case set(RampSmoothSlot)
    /// 슬라이더를 지금 값에서 이만큼 움직임(가설).
    case smooth(RampSmoothDelta)

    var function: RampSmoothFunction {
        switch self {
        case .set: .set
        case .smooth: .smooth
        }
    }

    /// 함수에 넘기는 float.
    var value: Float {
        switch self {
        case .set(let slot): slot.value
        case .smooth(let delta): delta.value
        }
    }

    var text: String {
        switch self {
        case .set(let slot): "set \(slot.text)"
        case .smooth(let delta): "smooth \(delta.text)"
        }
    }
}

/// 보낼 호출 하나. `offsetMs`는 그 동작 안에서는 첫 호출 기준, 전체 시각표에서는 기록 시작 기준이다.
struct RampSmoothCall: Equatable, Sendable {
    let offsetMs: Double
    let command: RampSmoothCommand
    /// 그 호출이 든 동작 이름. 예: `delta-single`
    let label: String

    var function: RampSmoothFunction { command.function }
    var value: Float { command.value }
}

/// 순서의 동작 하나(표의 1–6). 시작 칸을 `Set`으로 맞추고 기다린 뒤 `calls`를 부른다.
struct RampSmoothStep: Equatable, Sendable {
    let name: String
    /// 동작 앞에서 `Set`으로 맞출 칸.
    let start: RampSmoothSlot
    /// 시각은 첫 호출을 0으로 한다.
    let calls: [RampSmoothCall]
    /// 0·1을 넘기려고 일부러 만든 동작(4, 5번)이면 true.
    let clamps: Bool
}

enum RampSmoothPlan {
    /// 동작 사이 쉼(ms). 앞 동작의 마지막 호출부터 다음 동작의 시작 `Set`까지.
    static let pauseMs: Double = 2000
    /// 기록을 시작하고 이만큼(ms) 뒤에 첫 `Set`을 한다.
    static let startDelayMs: Double = 1000
    /// 동작마다 시작 `Set` 뒤 첫 호출까지 기다리는 시간(ms). 앞 동작이 어긋나도 알려진 값에서 시작하려는 것이다.
    static let startWaitMs: Double = 2000
    /// 마지막 호출(되돌림) 뒤 더 기록하는 시간(ms).
    static let tailMs: Double = 2000
    /// 키 누르고 있기 흉내: 둘째 호출까지의 간격(ms)과 그 뒤 호출 사이 간격(ms). `RampScript`의 값과 같다.
    static let holdFirstRepeatMs = RampScript.firstRepeatMs
    static let holdIntervalMs = RampScript.repeatIntervalMs
    /// 누르고 있기를 흉내 낸 뒤 끝 값에서 쉬는 시간(ms).
    static let holdSettleMs: Double = 2000
    /// 누르고 있기 흉내의 호출 수.
    static let holdCalls = 7
    /// 0·1을 넘기는 동작이 넘겨도 되는 양(칸). 2/16.
    static let maxOvershoot = 2

    private static func slot(_ k: Int) -> RampSmoothSlot { RampSmoothSlot(k)! }
    private static func delta(_ d: Int) -> RampSmoothDelta { RampSmoothDelta(d)! }

    private static func smoothCalls(label: String, deltas: [Int], offsets: [Double]) -> [RampSmoothCall] {
        precondition(deltas.count == offsets.count)
        return zip(deltas, offsets).map {
            RampSmoothCall(offsetMs: $1, command: .smooth(delta($0)), label: label)
        }
    }

    /// 2초 간격 호출 시각: 0, 2000, 4000, …
    private static func spaced(_ count: Int) -> [Double] {
        (0..<count).map { Double($0) * pauseMs }
    }

    /// 키 누르고 있기 흉내의 호출 시각: 0, 500, 533, 566, …(33ms 간격). 호출이 `count`개.
    static func holdOffsets(count: Int) -> [Double] {
        (0..<max(count, 0)).map { index in
            index == 0 ? 0 : holdFirstRepeatMs + holdIntervalMs * Double(index - 1)
        }
    }

    /// 1 delta-single: 8/16에서 `Smooth` +1, −1, +1, −1 (2초 간격). 예상 8→9→8→9→8.
    static let deltaSingle = RampSmoothStep(
        name: "delta-single", start: slot(8),
        calls: smoothCalls(label: "delta-single", deltas: [1, -1, 1, -1], offsets: spaced(4)),
        clamps: false
    )

    /// 2 delta-hold: 8/16에서 누르고 있기 시각(0, 500, 533, …, 665ms)으로 `Smooth` +1 7번, 2초 쉬고 같은 시각으로 −1 7번.
    /// 앞 목표 기준이면 15/16까지 갔다가 8/16으로 돌아온다. 지금 값 기준이면 그보다 덜 간다.
    static let deltaHold: RampSmoothStep = {
        let offsets = holdOffsets(count: holdCalls)
        let upCalls = smoothCalls(label: "delta-hold-up", deltas: Array(repeating: 1, count: holdCalls), offsets: offsets)
        let downStart = (offsets.last ?? 0) + holdSettleMs
        let downCalls = smoothCalls(
            label: "delta-hold-down", deltas: Array(repeating: -1, count: holdCalls), offsets: offsets.map { $0 + downStart }
        )
        return RampSmoothStep(name: "delta-hold", start: slot(8), calls: upCalls + downCalls, clamps: false)
    }()

    /// 3 delta-size: 8/16에서 `Smooth` +4, −4, +8, −8 (2초 간격). 예상 8→12→8→16→8. 변화 시간이 크기에 따라 다른지 본다.
    static let deltaSize = RampSmoothStep(
        name: "delta-size", start: slot(8),
        calls: smoothCalls(label: "delta-size", deltas: [4, -4, 8, -8], offsets: spaced(4)),
        clamps: false
    )

    /// 4 clamp-top: 15/16에서 `Smooth` +2. 1.0에서 멈출 것이고 로그 오른쪽은 1.0625일 것이다.
    static let clampTop = RampSmoothStep(
        name: "clamp-top", start: slot(15),
        calls: smoothCalls(label: "clamp-top", deltas: [2], offsets: [0]), clamps: true
    )

    /// 5 clamp-bottom: 1/16에서 `Smooth` −2. 0에서 멈출 것이고 로그 오른쪽은 −0.0625일 것이다. 화면이 가장 어두워진다.
    static let clampBottom = RampSmoothStep(
        name: "clamp-bottom", start: slot(1),
        calls: smoothCalls(label: "clamp-bottom", deltas: [-2], offsets: [0]), clamps: true
    )

    /// 6 set-single: 비교용. 8/16에서 `Set` 9, 8 (2초 간격). 곡선 없이 바로 바뀐다.
    static let setSingle = RampSmoothStep(
        name: "set-single", start: slot(8),
        calls: zip([9, 8], spaced(2)).map { RampSmoothCall(offsetMs: $1, command: .set(slot($0)), label: "set-single") },
        clamps: false
    )

    static let steps: [RampSmoothStep] = [deltaSingle, deltaHold, deltaSize, clampTop, clampBottom, setSingle]

    /// 동작의 시작 `Set`에 붙는 이름.
    static func startLabel(_ step: RampSmoothStep) -> String { "start-\(step.name)" }

    /// 순서를 시각 순서의 호출 목록으로 펼친다. 시각은 **기록 시작 기준** ms다.
    /// 동작마다 `Set`(시작 칸) → `startWaitMs` 기다림 → 호출들이고, 동작 사이는 마지막 호출부터 `pauseMs`다.
    /// 되돌림 호출은 들어 있지 않다(시작 값을 알아야 하고 Ctrl-C 때도 불러야 해서 실행 쪽이 맡는다).
    static func schedule() -> [RampSmoothCall] {
        var result: [RampSmoothCall] = []
        var cursor = startDelayMs
        for step in steps {
            result.append(RampSmoothCall(offsetMs: cursor, command: .set(step.start), label: startLabel(step)))
            let callsStart = cursor + startWaitMs
            result += step.calls.map {
                RampSmoothCall(offsetMs: callsStart + $0.offsetMs, command: $0.command, label: $0.label)
            }
            cursor = callsStart + (step.calls.map(\.offsetMs).max() ?? 0) + pauseMs
        }
        return result
    }

    /// 마지막 호출의 시각(ms, 기록 시작 기준).
    static var lastCallMs: Double {
        schedule().map(\.offsetMs).max() ?? 0
    }

    /// 되돌림을 부르는 시각(ms, 기록 시작 기준): 마지막 호출 `pauseMs` 뒤.
    static var restoreMs: Double { lastCallMs + pauseMs }

    /// 기록 시간(초): 되돌림 + 꼬리를 올림한다.
    static var recordSeconds: Int {
        Int(((restoreMs + tailMs) / 1000).rounded(.up))
    }

    /// 분석에서 뺄 구간의 끝(ms, 기록 시작 기준): 첫 `Set`과 기다림.
    static var analysisStartMs: Double { startDelayMs + startWaitMs }

    /// 동작의 시작 칸에서 호출을 차례로 했을 때 호출마다의 "예상 칸". `Set`은 그 칸, `Smooth`는 지금 칸에 변화량을 더한 값이다.
    /// 0과 16으로 자르지 않는다(넘으면 드러나게).
    static func expectedSlots(_ step: RampSmoothStep) -> [Int] {
        var current = step.start.k
        return step.calls.map { call in
            switch call.command {
            case .set(let slot): current = slot.k
            case .smooth(let delta): current += delta.d
            }
            return current
        }
    }

    /// 예상 칸이 0–16을 넘은 양(칸). 안 넘으면 0.
    static func overshoot(_ step: RampSmoothStep) -> Int {
        let slots = [step.start.k] + expectedSlots(step)
        let above = (slots.max() ?? 0) - RampGrid.stepsPerRange
        let below = -(slots.min() ?? 0)
        return max(above, below, 0)
    }
}

/// `calls.csv`: 부른 호출마다 한 줄. `call_us`는 함수가 돌아오기까지 걸린 시간(마이크로초)이다.
struct RampSmoothRecord: Equatable, Sendable {
    /// 부르기 직전의 `MachClock` 값.
    let startNs: UInt64
    /// 돌아온 직후의 `MachClock` 값.
    let endNs: UInt64
    let function: RampSmoothFunction
    /// 넘긴 float 그대로. `Set`은 슬라이더 위치, `Smooth`는 변화량(음수일 수 있다).
    let value: Float
    let status: Int32
    let label: String

    var callMicroseconds: Double {
        Double(endNs &- startNs) / 1000
    }
}

enum RampSmoothCSV {
    static let header = csvLine(["t_ms", "wall", "function", "value", "status", "call_us", "label"])

    static func line(_ record: RampSmoothRecord, clock: RampClock) -> String {
        csvLine([
            clock.tMsText(record.startNs), clock.wallText(record.startNs),
            record.function.rawValue, String(record.value), String(record.status),
            String(format: "%.0f", record.callMicroseconds), record.label,
        ])
    }
}
