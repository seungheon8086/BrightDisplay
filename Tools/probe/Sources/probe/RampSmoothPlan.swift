import Foundation

// `probe ramp-smooth`의 순서. 인자 풀이, 칸 값 계산, 동작을 (시각, 호출) 목록으로 펼치는 순수 함수. (#88)
// 시간 인자는 없다: `DisplayServicesSetBrightnessSmooth`는 (디스플레이, float) 둘뿐이라고 디스어셈블로 확인했다
// (`docs/research/private-apis.md`). 그래서 계획의 4번(smooth-param)은 만들지 않았다.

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
}

/// 슬라이더에 쓰는 값. 모두 k/16 칸이다(k는 0–16).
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

    /// 읽은 슬라이더 값에 가장 가까운 칸. 0–1 밖은 끝 칸으로 자른다.
    static func nearest(toSlider value: Double) -> RampSmoothSlot {
        let k = min(max(Int((value * Double(stepsPerRange)).rounded()), 0), stepsPerRange)
        return RampSmoothSlot(k)!
    }
}

/// 보낼 호출 하나. `offsetMs`는 그 동작 묶음의 시작 기준이다.
struct RampSmoothCall: Equatable, Sendable {
    let offsetMs: Double
    let function: RampSmoothFunction
    let slot: RampSmoothSlot
    /// 그 호출이 든 동작 이름. 예: `smooth-single`
    let label: String
}

/// 순서의 동작 하나(표의 1–3). 준비(0)와 되돌림(끝)은 따로 다룬다.
struct RampSmoothStep: Equatable, Sendable {
    let name: String
    let calls: [RampSmoothCall]
}

enum RampSmoothPlan {
    /// 동작 사이 쉼(ms). 앞 동작의 마지막 호출부터 다음 동작의 첫 호출까지.
    static let pauseMs: Double = 2000
    /// 기록을 시작하고 이만큼(ms) 뒤에 준비를 시작한다.
    static let startDelayMs: Double = 1000
    /// 준비(`Set` 8/16) 뒤 기다리는 시간(ms). 이 구간은 분석에서 뺀다.
    static let prepareWaitMs: Double = 3000
    /// 마지막 호출(되돌림) 뒤 더 기록하는 시간(ms).
    static let tailMs: Double = 2000
    /// 키 누르고 있기 흉내: 둘째 호출까지의 간격(ms)과 그 뒤 호출 사이 간격(ms). `RampScript`의 값과 같다.
    static let holdFirstRepeatMs = RampScript.firstRepeatMs
    static let holdIntervalMs = RampScript.repeatIntervalMs
    /// 누르고 있기를 흉내 낸 뒤 끝 값에서 쉬는 시간(ms).
    static let holdSettleMs: Double = 2000

    /// 비교 기준 칸: 8/16과 9/16.
    static let base = RampSmoothSlot(8)!
    static let next = RampSmoothSlot(9)!

    private static func slot(_ k: Int) -> RampSmoothSlot { RampSmoothSlot(k)! }

    /// 같은 함수로 칸 `slots[i]`를 `offsets[i]`ms에 부르는 호출 목록.
    private static func calls(
        _ function: RampSmoothFunction, label: String, slots: [Int], offsets: [Double]
    ) -> [RampSmoothCall] {
        precondition(slots.count == offsets.count)
        return zip(slots, offsets).map {
            RampSmoothCall(offsetMs: $1, function: function, slot: slot($0), label: label)
        }
    }

    /// 키 누르고 있기 흉내의 호출 시각: 0, 500, 533, 566, …(33ms 간격). 호출이 `count`개.
    static func holdOffsets(count: Int) -> [Double] {
        (0..<max(count, 0)).map { index in
            switch index {
            case 0: 0
            default: holdFirstRepeatMs + holdIntervalMs * Double(index - 1)
            }
        }
    }

    /// 1 smooth-single: `Smooth` 9/16 → 8/16 → 9/16 → 8/16. 호출 사이는 쉼 2초(앞 호출 시각부터).
    static let smoothSingle = RampSmoothStep(
        name: "smooth-single",
        calls: calls(
            .smooth, label: "smooth-single", slots: [9, 8, 9, 8],
            offsets: (0..<4).map { Double($0) * pauseMs }
        )
    )

    /// 2 smooth-hold: 키 누르고 있기 흉내(모두 `Smooth`). 8/16에서 시작해
    /// 오름: 9, 10, 11, 12, 13, 14, 15 (7번, 0 / 500 / 533 / … / 665ms)를 부르고, 2초 쉰 뒤
    /// 내림: 14, 13, 12, 11, 10, 9, 8 (7번, 같은 시각 모양)을 부른다. 내림은 15/16에서 8/16까지 간다.
    static let smoothHold: RampSmoothStep = {
        let offsets = holdOffsets(count: 7)
        let up = calls(.smooth, label: "smooth-hold-up", slots: Array(9...15), offsets: offsets)
        let downStart = (offsets.last ?? 0) + holdSettleMs
        let down = calls(
            .smooth, label: "smooth-hold-down", slots: Array((8...14).reversed()),
            offsets: offsets.map { $0 + downStart }
        )
        return RampSmoothStep(name: "smooth-hold", calls: up + down)
    }()

    /// 3 set-single: 비교용. `Set` 9/16 → 8/16.
    static let setSingle = RampSmoothStep(
        name: "set-single",
        calls: calls(.set, label: "set-single", slots: [9, 8], offsets: [0, pauseMs])
    )

    static let steps: [RampSmoothStep] = [smoothSingle, smoothHold, setSingle]

    /// 준비: `Set`으로 8/16.
    static let prepare = RampSmoothCall(offsetMs: 0, function: .set, slot: base, label: "prepare")

    /// 순서를 시각 순서의 호출 목록으로 펼친다. 시각은 **기록 시작 기준** ms다.
    /// 준비는 `startDelayMs`, 준비 뒤 `prepareWaitMs` 기다린 다음 동작들이 `pauseMs` 간격으로 이어진다.
    /// 되돌림 호출은 들어 있지 않다(시작 값을 알아야 하고 Ctrl-C 때도 불러야 해서 실행 쪽이 맡는다).
    static func schedule() -> [RampSmoothCall] {
        var result: [RampSmoothCall] = []
        func shifted(_ call: RampSmoothCall, by start: Double) -> RampSmoothCall {
            RampSmoothCall(offsetMs: start + call.offsetMs, function: call.function, slot: call.slot, label: call.label)
        }
        result.append(shifted(prepare, by: startDelayMs))
        var cursor = startDelayMs + prepareWaitMs
        for step in steps {
            let start = cursor
            result += step.calls.map { shifted($0, by: start) }
            cursor = start + (step.calls.map(\.offsetMs).max() ?? 0) + pauseMs
        }
        return result
    }

    /// 순서가 끝나는 시각(ms, 기록 시작 기준): 마지막 호출.
    static var lastCallMs: Double {
        schedule().map(\.offsetMs).max() ?? 0
    }

    /// 기록 시간(초): 마지막 호출 + 되돌림 쉼 + 꼬리를 올림한다. 되돌림은 마지막 호출 `pauseMs` 뒤에 한다.
    static var recordSeconds: Int {
        Int(((lastCallMs + pauseMs + tailMs) / 1000).rounded(.up))
    }

    /// 되돌림을 부르는 시각(ms, 기록 시작 기준).
    static var restoreMs: Double { lastCallMs + pauseMs }

    /// 분석에서 뺄 구간의 끝(ms, 기록 시작 기준): 준비 호출 + 기다림.
    static var analysisStartMs: Double { startDelayMs + prepareWaitMs }
}

/// `calls.csv`: 부른 호출마다 한 줄. `call_us`는 함수가 돌아오기까지 걸린 시간(마이크로초)이다.
struct RampSmoothRecord: Equatable, Sendable {
    /// 부르기 직전의 `MachClock` 값.
    let startNs: UInt64
    /// 돌아온 직후의 `MachClock` 값.
    let endNs: UInt64
    let function: RampSmoothFunction
    /// 쓴 값(0–1).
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
