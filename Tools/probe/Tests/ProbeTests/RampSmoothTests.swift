import Foundation
import Testing
@testable import probe

@Suite("ramp-smooth 인자 풀이")
struct RampSmoothArgumentsTests {
    @Test("인자가 없어야 한다")
    func none() {
        #expect(RampSmoothArguments.parse([]) == .success(RampSmoothArguments()))
    }

    @Test("인자가 있으면 거부한다", arguments: [["30"], ["--app", "a"], [""], ["a", "b"]])
    func rejects(arguments: [String]) {
        guard case .failure = RampSmoothArguments.parse(arguments) else {
            Issue.record("\(arguments)가 받아들여짐")
            return
        }
    }
}

@Suite("ramp-smooth 값: Set은 절대 칸, Smooth는 변화량")
struct RampSmoothValueTests {
    @Test("Set 칸은 0–16만 만들 수 있다", arguments: [-1, 17, 100, Int.min])
    func slotOutOfRange(k: Int) {
        #expect(RampSmoothSlot(k) == nil)
    }

    @Test("Set 칸 k/16이 Float로 정확하다")
    func slotValues() {
        for k in 0...16 {
            let slot = RampSmoothSlot(k)
            #expect(slot?.value == Float(k) / 16)
            #expect(slot.map { $0.value * 16 == Float(k) } == true)
        }
        #expect(RampSmoothSlot(0)?.value == 0)
        #expect(RampSmoothSlot(16)?.value == 1)
        #expect(RampSmoothSlot(9)?.text == "9/16")
    }

    @Test("변화량 d는 −16…16이고 0은 만들 수 없다", arguments: [0, -17, 17, 100, Int.min, Int.max])
    func deltaOutOfRange(d: Int) {
        #expect(RampSmoothDelta(d) == nil)
    }

    @Test("변화량 d/16은 부호를 지켜 Float로 정확하다")
    func deltaValues() {
        for d in (-16...16) where d != 0 {
            let delta = RampSmoothDelta(d)
            #expect(delta?.value == Float(d) / 16)
            #expect(delta.map { $0.value * 16 == Float(d) } == true)
        }
        #expect(RampSmoothDelta(-1)?.value == -0.0625)
        #expect(RampSmoothDelta(-1)?.text == "-1/16")
        #expect(RampSmoothDelta(4)?.text == "+4/16")
    }

    @Test("명령은 함수와 넘기는 float를 그대로 가진다")
    func command() {
        let set = RampSmoothCommand.set(RampSmoothSlot(9)!)
        #expect(set.function == .set && set.value == 0.5625)
        let smooth = RampSmoothCommand.smooth(RampSmoothDelta(-2)!)
        #expect(smooth.function == .smooth && smooth.value == -0.125)
        #expect(smooth.text == "smooth -2/16")
    }

    @Test("쓰기 직전 범위: Set은 0–1, Smooth는 −1…1, 유한하지 않으면 거부")
    func allowedRanges() {
        #expect(RampSmoothFunction.set.allows(0) && RampSmoothFunction.set.allows(1))
        #expect(!RampSmoothFunction.set.allows(-0.0625) && !RampSmoothFunction.set.allows(1.0625))
        #expect(RampSmoothFunction.smooth.allows(-1) && RampSmoothFunction.smooth.allows(1) && RampSmoothFunction.smooth.allows(-0.0625))
        #expect(!RampSmoothFunction.smooth.allows(1.0625) && !RampSmoothFunction.smooth.allows(-1.5))
        for function in [RampSmoothFunction.set, .smooth] {
            #expect(!function.allows(.nan) && !function.allows(.infinity) && !function.allows(-.infinity))
        }
    }
}

@Suite("ramp-smooth 순서 펼치기")
struct RampSmoothPlanTests {
    private func shape(_ step: RampSmoothStep) -> [String] {
        step.calls.map { "\(Int($0.offsetMs)) \($0.command.text)" }
    }

    @Test("순서는 여섯 동작이고 이름·시작 칸이 표와 같다")
    func steps() {
        #expect(RampSmoothPlan.steps.map(\.name) == [
            "delta-single", "delta-hold", "delta-size", "clamp-top", "clamp-bottom", "set-single",
        ])
        #expect(RampSmoothPlan.steps.map(\.start.k) == [8, 8, 8, 15, 1, 8])
        #expect(RampSmoothPlan.steps.map(\.clamps) == [false, false, false, true, true, false])
    }

    @Test("1 delta-single: +1, −1, +1, −1, 2초 간격")
    func deltaSingle() {
        #expect(shape(RampSmoothPlan.deltaSingle) == [
            "0 smooth +1/16", "2000 smooth -1/16", "4000 smooth +1/16", "6000 smooth -1/16",
        ])
    }

    @Test("2 delta-hold: 누르고 있기 시각(0, 500, 533, …, 665)으로 +1 7번, 2초 쉬고 같은 시각으로 −1 7번")
    func deltaHold() {
        #expect(shape(RampSmoothPlan.deltaHold) == [
            "0 smooth +1/16", "500 smooth +1/16", "533 smooth +1/16", "566 smooth +1/16",
            "599 smooth +1/16", "632 smooth +1/16", "665 smooth +1/16",
            "2665 smooth -1/16", "3165 smooth -1/16", "3198 smooth -1/16", "3231 smooth -1/16",
            "3264 smooth -1/16", "3297 smooth -1/16", "3330 smooth -1/16",
        ])
    }

    @Test("누르고 있기 시각: 0, 500, 그 뒤 33ms 간격")
    func holdOffsets() {
        #expect(RampSmoothPlan.holdOffsets(count: 0) == [])
        #expect(RampSmoothPlan.holdOffsets(count: 1) == [0])
        #expect(RampSmoothPlan.holdOffsets(count: 3) == [0, 500, 533])
    }

    @Test("3 delta-size: +4, −4, +8, −8, 2초 간격")
    func deltaSize() {
        #expect(shape(RampSmoothPlan.deltaSize) == [
            "0 smooth +4/16", "2000 smooth -4/16", "4000 smooth +8/16", "6000 smooth -8/16",
        ])
    }

    @Test("4 clamp-top: 15/16에서 +2, 5 clamp-bottom: 1/16에서 −2")
    func clamps() {
        #expect(shape(RampSmoothPlan.clampTop) == ["0 smooth +2/16"])
        #expect(shape(RampSmoothPlan.clampBottom) == ["0 smooth -2/16"])
    }

    @Test("6 set-single: Set 9, 8, 2초 간격")
    func setSingle() {
        #expect(shape(RampSmoothPlan.setSingle) == ["0 set 9/16", "2000 set 8/16"])
        #expect(RampSmoothPlan.setSingle.calls.allSatisfy { $0.function == .set })
    }

    @Test("Smooth는 변화량 동작에서만, Set은 시작과 비교 동작에서만 쓴다")
    func functionsPerStep() {
        for step in RampSmoothPlan.steps where step.name != "set-single" {
            #expect(step.calls.allSatisfy { $0.function == .smooth })
        }
    }

    @Test("전체 시각표: 동작마다 시작 Set, 2초 기다림, 호출들, 동작 사이 2초")
    func schedule() {
        let calls = RampSmoothPlan.schedule()
        func line(_ call: RampSmoothCall) -> String { "\(Int(call.offsetMs)) \(call.command.text) \(call.label)" }
        let lines = calls.map(line)
        // Set 6번 + 4 + 14 + 4 + 1 + 1 + 2
        #expect(calls.count == 6 + 4 + 14 + 4 + 1 + 1 + 2)

        // 각 동작의 시작 Set은 그 동작의 첫 호출 2초 앞이다.
        let expectedSets = [
            ("start-delta-single", 1000, 8), ("start-delta-hold", 11000, 8), ("start-delta-size", 18330, 8),
            ("start-clamp-top", 28330, 15), ("start-clamp-bottom", 32330, 1), ("start-set-single", 36330, 8),
        ]
        for (label, at, k) in expectedSets {
            let set = calls.first { $0.label == label }
            #expect(set?.offsetMs == Double(at) && set?.command == .set(RampSmoothSlot(k)!), "\(label)")
            let firstCall = calls.first { call in
                call.label.hasPrefix(String(label.dropFirst("start-".count))) && call.label != label
            }
            #expect(firstCall?.offsetMs == Double(at) + 2000, "\(label)의 첫 호출")
        }
        #expect(lines.first == "1000 set 8/16 start-delta-single")
        #expect(lines.contains("3000 smooth +1/16 delta-single"))
        #expect(lines.contains("9000 smooth -1/16 delta-single"))
        #expect(lines.contains("13000 smooth +1/16 delta-hold-up"))
        #expect(lines.contains("16330 smooth -1/16 delta-hold-down"))
        #expect(lines.contains("30330 smooth +2/16 clamp-top"))
        #expect(lines.contains("34330 smooth -2/16 clamp-bottom"))
        #expect(lines.last == "40330 set 8/16 set-single")
        #expect(RampSmoothPlan.lastCallMs == 40330)
    }

    @Test("동작 사이 쉼: 앞 동작의 마지막 호출에서 다음 시작 Set까지 2초")
    func pauseBetweenSteps() {
        let calls = RampSmoothPlan.schedule()
        let starts = calls.filter { $0.label.hasPrefix("start-") }.map(\.offsetMs)
        let lastOfStep = [9000, 16330, 26330, 30330, 34330].map(Double.init)
        #expect(Array(starts.dropFirst()) == lastOfStep.map { $0 + 2000 })
    }

    @Test("호출은 시각 순서이다")
    func ordered() {
        let calls = RampSmoothPlan.schedule()
        #expect(zip(calls, calls.dropFirst()).allSatisfy { $0.offsetMs <= $1.offsetMs })
    }

    @Test("기록 시간: 마지막 호출 + 쉼 2초 = 되돌림, + 꼬리 2초를 올림해 45초")
    func duration() {
        #expect(RampSmoothPlan.restoreMs == 42330)
        #expect(RampSmoothPlan.recordSeconds == 45)
        #expect(RampSmoothPlan.analysisStartMs == 3000)
    }
}

@Suite("ramp-smooth 안전: 예상 값이 0–1 안")
struct RampSmoothSafetyTests {
    @Test("예상 칸: 시작 칸에 변화량을 차례로 더한다(Set은 그 칸)")
    func expectedSlots() {
        #expect(RampSmoothPlan.expectedSlots(RampSmoothPlan.deltaSingle) == [9, 8, 9, 8])
        #expect(RampSmoothPlan.expectedSlots(RampSmoothPlan.deltaHold) == [9, 10, 11, 12, 13, 14, 15, 14, 13, 12, 11, 10, 9, 8])
        #expect(RampSmoothPlan.expectedSlots(RampSmoothPlan.deltaSize) == [12, 8, 16, 8])
        #expect(RampSmoothPlan.expectedSlots(RampSmoothPlan.clampTop) == [17])
        #expect(RampSmoothPlan.expectedSlots(RampSmoothPlan.clampBottom) == [-1])
        #expect(RampSmoothPlan.expectedSlots(RampSmoothPlan.setSingle) == [9, 8])
    }

    @Test("4·5번을 뺀 동작은 예상 값이 모두 0–16칸(0–1) 안이다")
    func staysInRange() {
        for step in RampSmoothPlan.steps where !step.clamps {
            let slots = [step.start.k] + RampSmoothPlan.expectedSlots(step)
            #expect(slots.allSatisfy { (0...16).contains($0) }, "\(step.name)")
            #expect(RampSmoothPlan.overshoot(step) == 0, "\(step.name)")
        }
    }

    @Test("4·5번은 일부러 넘기되 넘는 양이 2/16 이하다")
    func clampOvershoot() {
        for step in RampSmoothPlan.steps where step.clamps {
            let overshoot = RampSmoothPlan.overshoot(step)
            #expect(overshoot >= 1 && overshoot <= RampSmoothPlan.maxOvershoot, "\(step.name)")
        }
        #expect(RampSmoothPlan.overshoot(RampSmoothPlan.clampTop) == 1)
        #expect(RampSmoothPlan.overshoot(RampSmoothPlan.clampBottom) == 1)
        #expect(RampSmoothPlan.maxOvershoot == 2)
    }

    @Test("넘기는 float는 모두 쓰기 직전 범위 안이고 k/16 또는 d/16이다")
    func valuesAllowed() {
        for call in RampSmoothPlan.schedule() {
            #expect(call.function.allows(call.value), "\(call.label)")
            // 16배 하면 정수가 된다(k/16, d/16).
            #expect((call.value * 16).rounded() == call.value * 16, "\(call.label)")
        }
        #expect(RampSmoothFunction.set.rawValue == "DisplayServicesSetBrightness")
        #expect(RampSmoothFunction.smooth.rawValue == "DisplayServicesSetBrightnessSmooth")
    }

    @Test("모든 동작은 Set으로 시작 칸을 맞추고 시작한다")
    func everyStepStartsWithSet() {
        let calls = RampSmoothPlan.schedule()
        for step in RampSmoothPlan.steps {
            let start = calls.first { $0.label == RampSmoothPlan.startLabel(step) }
            #expect(start?.function == .set, "\(step.name)")
            #expect(start?.command == .set(step.start), "\(step.name)")
        }
    }
}

@Suite("ramp-smooth 기록 글")
struct RampSmoothReportTests {
    @Test("calls.csv 줄: 넘긴 float를 그대로(음수 포함)")
    func csv() {
        let clock = RampClock(startNs: 1_000_000_000, startEpochMicroseconds: 0, timeZone: TimeZone(identifier: "UTC")!)
        let record = RampSmoothRecord(
            startNs: 1_004_500_000, endNs: 1_004_750_000, function: .smooth, value: -0.0625, status: 0, label: "delta-single"
        )
        #expect(RampSmoothCSV.header == "t_ms,wall,function,value,status,call_us,label")
        #expect(RampSmoothCSV.line(record, clock: clock)
            == "4.5,1970-01-01 00:00:00.004500,DisplayServicesSetBrightnessSmooth,-0.0625,0,250,delta-single")
        #expect(record.callMicroseconds == 250)
    }

    @Test("되돌림 확인: 같으면 확인됨, 오차 밖이면 다름, 못 읽으면 확인 못 함, 호출이 실패하면 다름")
    func restoreVerdict() {
        let ok = RampSmoothReport.RestoreVerdict(wanted: 0.53125, read: 0.53125, status: 0)
        #expect(ok.matches && ok.text.contains("확인됨"))
        #expect(RampSmoothReport.RestoreVerdict(wanted: 0.5, read: 0.5005, status: 0).matches)
        let off = RampSmoothReport.RestoreVerdict(wanted: 0.5, read: 0.6, status: 0)
        #expect(!off.matches && off.text.contains("다름"))
        let unread = RampSmoothReport.RestoreVerdict(wanted: 0.5, read: nil, status: 0)
        #expect(!unread.matches && unread.text.contains("확인 못 함"))
        let failed = RampSmoothReport.RestoreVerdict(wanted: 0.5, read: 0.5, status: 1000)
        #expect(!failed.matches && failed.text.contains("반환값 1000"))
        #expect(!RampSmoothReport.RestoreVerdict(wanted: 0.5, read: 0.5, status: nil).matches)
    }

    @Test("자동 밝기 글")
    func autoBrightness() {
        #expect(RampSmoothReport.autoBrightnessText(.bool(true)) == "켜짐")
        #expect(RampSmoothReport.autoBrightnessText(.bool(false)) == "꺼짐")
        #expect(RampSmoothReport.autoBrightnessText(.integer(1)) == "켜짐")
        #expect(RampSmoothReport.autoBrightnessText(.integer(0)) == "꺼짐")
        #expect(RampSmoothReport.autoBrightnessText(nil) == "알 수 없음")
        #expect(RampSmoothReport.autoBrightnessText(.string("x")) == "알 수 없음")
    }

    @Test("호출 통계: 함수마다 수, 실패 수, 걸린 시간의 중앙값·최대")
    func callLines() {
        func record(_ function: RampSmoothFunction, us: UInt64, status: Int32 = 0) -> RampSmoothRecord {
            RampSmoothRecord(startNs: 0, endNs: us * 1000, function: function, value: 0.5, status: status, label: "x")
        }
        let lines = RampSmoothReport.callLines([
            record(.smooth, us: 100), record(.smooth, us: 300), record(.smooth, us: 200, status: 1000), record(.set, us: 50),
        ])
        #expect(lines == [
            "## 호출 (4개)",
            "DisplayServicesSetBrightness: 1번, 반환값이 0이 아닌 것 0번, 돌아오기까지 중앙값 50 µs · 최대 50 µs",
            "DisplayServicesSetBrightnessSmooth: 3번, 반환값이 0이 아닌 것 1번, 돌아오기까지 중앙값 200 µs · 최대 300 µs",
        ])
        #expect(RampSmoothReport.callLines([]) == ["## 호출 (0개)"])
    }
}

@Suite("ramp-smooth 호출별 표: 로그 풀이")
struct RampSmoothLogParsingTests {
    @Test("transition 줄의 두 수: 양수와 음수")
    func transition() {
        let positive = RampSmoothTable.parseTransition(message: "smoothing brightness transition 0.500000 -> 1.062500")
        #expect(positive?.from == 0.5 && positive?.to == 1.0625)
        let negative = RampSmoothTable.parseTransition(message: "smoothing brightness transition 0.000000 -> -0.062500")
        #expect(negative?.from == 0 && negative?.to == -0.0625)
        let bothNegative = RampSmoothTable.parseTransition(message: "smoothing brightness transition -0.062500 -> -0.125000")
        #expect(bothNegative?.from == -0.0625 && bothNegative?.to == -0.125)
    }

    @Test("다른 줄은 풀지 않는다", arguments: [
        "", "brightness update 0.5", "smoothing brightness transition 0.5", "smoothing brightness transition a -> b",
        "swap brightness 0.5 -> 0.6",
    ])
    func notTransition(message: String) {
        #expect(RampSmoothTable.parseTransition(message: message) == nil)
    }

    @Test("로그 timestamp를 마이크로초로: 시간대 +0900, −0500, +09:00은 같은 순간")
    func timestamp() {
        // 2026-11-28 14:30:05.123456 UTC = 1795876205.123456초
        let expected: Int64 = 1_795_876_205_123_456
        #expect(RampSmoothTable.parseTimestamp("2026-11-28 23:30:05.123456+0900") == expected)
        #expect(RampSmoothTable.parseTimestamp("2026-11-28 09:30:05.123456-0500") == expected)
        #expect(RampSmoothTable.parseTimestamp("2026-11-28 23:30:05.123456+09:00") == expected)
        #expect(RampSmoothTable.parseTimestamp("2026-11-28 14:30:05.123456+0000") == expected)
    }

    @Test("소수부: 없으면 0, 짧으면 자리를 채우고, 길면 6자리까지")
    func fraction() {
        let whole: Int64 = 1_795_876_205_000_000
        #expect(RampSmoothTable.parseTimestamp("2026-11-28 14:30:05+0000") == whole)
        #expect(RampSmoothTable.parseTimestamp("2026-11-28 14:30:05.5+0000") == whole + 500_000)
        #expect(RampSmoothTable.parseTimestamp("2026-11-28 14:30:05.000783+0000") == whole + 783)
        #expect(RampSmoothTable.parseTimestamp("2026-11-28 14:30:05.1234567+0000") == whole + 123_456)
    }

    @Test("이상한 timestamp는 nil", arguments: [
        "", "garbage", "2026-11-28", "2026-11-28 14:30:05", "2026-11-28 14:30:05.+0000", "2026-11-28 14:30:xx.1+0000",
        "2026-11-28 14:30:05.1+09",
    ])
    func badTimestamp(text: String) {
        #expect(RampSmoothTable.parseTimestamp(text) == nil)
    }

    @Test("ndjson에서 transition 줄만 시각 순서로 모으고 기록 시작 기준 ms로 바꾼다")
    func ndjson() {
        // 시작 = 2026-11-28 14:30:05.000000 UTC
        let clock = RampClock(startNs: 0, startEpochMicroseconds: 1_795_876_205_000_000, timeZone: TimeZone(identifier: "UTC")!)
        let text = [
            "Filtering the log data using \"...\"",
            #"{"eventMessage":"smoothing brightness transition 1.000000 -> 1.500000","timestamp":"2026-11-28 23:30:05.900000+0900"}"#,
            #"{"eventMessage":"brightness update 0.5","timestamp":"2026-11-28 23:30:05.500000+0900"}"#,
            #"{"eventMessage":"smoothing brightness transition 0.500000 -> 1.062500","timestamp":"2026-11-28 23:30:05.831620+0900"}"#,
            #"{"eventMessage":"smoothing brightness transition 0.000000 -> -0.062500"}"#,
            "{not json",
        ].joined(separator: "\n")
        let result = RampSmoothTable.transitions(fromNDJSON: Data(text.utf8), clock: clock)
        #expect(result.count == 2)
        #expect(abs(result[0].tMs - 831.62) < 1e-6 && result[0].from == 0.5 && result[0].to == 1.0625)
        #expect(abs(result[1].tMs - 900) < 1e-6 && result[1].to == 1.5)
    }
}

@Suite("ramp-smooth 호출별 표: 칸 계산")
struct RampSmoothTableRowsTests {
    private func smooth(_ t: Double, _ delta: Float, label: String = "x") -> RampSmoothCallPoint {
        RampSmoothCallPoint(tMs: t, function: .smooth, label: label, value: delta)
    }

    private func set(_ t: Double) -> RampSmoothCallPoint {
        RampSmoothCallPoint(tMs: t, function: .set, label: "start", value: 0.5)
    }

    private func slider(_ t: Double, _ value: Double) -> RampSliderPoint { RampSliderPoint(tMs: t, value: value) }

    @Test("Smooth 호출마다 한 줄이고 Set은 줄이 되지 않는다")
    func onlySmooth() {
        let rows = RampSmoothTable.rows(calls: [set(0), smooth(100, 0.0625), smooth(2100, -0.0625), set(4100)], sliders: [], transitions: [])
        #expect(rows.map(\.tMs) == [100, 2100])
        #expect(rows.map(\.delta) == [0.0625, -0.0625])
    }

    @Test("한 호출의 칸: 직전 슬라이더, 로그 두 수, 창 끝 직전 슬라이더")
    func fullRow() {
        let rows = RampSmoothTable.rows(
            calls: [set(0), smooth(100, 0.0625, label: "delta-single"), smooth(2100, -0.0625, label: "delta-single"), set(4100)],
            sliders: [slider(0, 0.5), slider(120, 0.5625), slider(2120, 0.5)],
            transitions: [
                RampSmoothTransition(tMs: 101.3, from: 0.5, to: 0.5625),
                RampSmoothTransition(tMs: 2101.3, from: 0.5625, to: 0.5),
            ]
        )
        #expect(rows.count == 2)
        #expect(rows[0] == RampSmoothTableRow(
            tMs: 100, label: "delta-single", delta: 0.0625, sliderBefore: 0.5, logFrom: 0.5, logTo: 0.5625, sliderEnd: 0.5625, rampMs: 0
        ))
        #expect(rows[1].sliderBefore == 0.5625 && rows[1].logFrom == 0.5625 && rows[1].logTo == 0.5 && rows[1].sliderEnd == 0.5)
    }

    @Test("호출 뒤 300ms 안에 로그가 없으면 비운다(300ms 안은 있음)")
    func logWindow() {
        func row(logAt: Double) -> RampSmoothTableRow {
            RampSmoothTable.rows(
                calls: [smooth(100, 0.5), set(5000)], sliders: [],
                transitions: [RampSmoothTransition(tMs: logAt, from: 1, to: 1.5)]
            )[0]
        }
        #expect(row(logAt: 400).logFrom == 1)
        #expect(row(logAt: 400.1).logFrom == nil)
        #expect(row(logAt: 2000).logTo == nil)
        // 호출보다 앞의 로그는 이 호출의 것이 아니다.
        #expect(row(logAt: 99.9).logFrom == nil)
        #expect(RampSmoothTable.rows(calls: [smooth(100, 0.5)], sliders: [], transitions: [])[0].logFrom == nil)
    }

    @Test("로그 줄은 다음 호출 전까지만 이 호출의 것이다(한 줄이 두 호출에 붙지 않는다)")
    func logBelongsToOneCall() {
        let rows = RampSmoothTable.rows(
            calls: [smooth(0, 0.0625), smooth(33, 0.0625), set(5000)], sliders: [],
            transitions: [RampSmoothTransition(tMs: 34, from: 0.5, to: 0.5625)]
        )
        #expect(rows[0].logFrom == nil)
        #expect(rows[1].logFrom == 0.5 && rows[1].logTo == 0.5625)
    }

    @Test("ramp_ms: 창 안에서 슬라이더가 처음 바뀐 때부터 마지막으로 바뀐 때까지. 안 바뀌면 비움")
    func ramp() {
        let moving = RampSmoothTable.rows(
            calls: [smooth(100, 0.5), set(2100)],
            sliders: [slider(0, 0.5), slider(110, 0.6), slider(150, 0.8), slider(190, 1.0)], transitions: []
        )[0]
        #expect(moving.rampMs == 80)
        #expect(moving.sliderBefore == 0.5 && moving.sliderEnd == 1.0)

        let still = RampSmoothTable.rows(calls: [smooth(100, 0.5), set(2100)], sliders: [slider(0, 0.5)], transitions: [])[0]
        #expect(still.rampMs == nil && still.sliderEnd == 0.5)
    }

    @Test("창은 다음 호출 직전까지: 다음 호출 뒤의 슬라이더 변화는 세지 않는다")
    func windowEndsAtNextCall() {
        let rows = RampSmoothTable.rows(
            calls: [smooth(0, 0.0625), smooth(33, 0.0625), set(5000)],
            sliders: [slider(-10, 0.5), slider(10, 0.5625), slider(40, 0.625)], transitions: []
        )
        #expect(rows[0].sliderEnd == 0.5625 && rows[0].rampMs == 0)
        #expect(rows[1].sliderBefore == 0.5625 && rows[1].sliderEnd == 0.625 && rows[1].rampMs == 0)
    }

    @Test("마지막 호출은 1.5초 창: 1.5초 안의 값은 세고 그 뒤는 세지 않는다")
    func lastCallWindow() {
        let row = RampSmoothTable.rows(
            calls: [smooth(0, 0.5)], sliders: [slider(-5, 0.5), slider(10, 1.0), slider(1400, 0.9), slider(1600, 0.1)], transitions: []
        )[0]
        #expect(row.sliderEnd == 0.9)
        #expect(row.rampMs == 1390)
    }

    @Test("다음 호출이 1.5초보다 멀어도 창은 1.5초에서 끝난다")
    func farNextCall() {
        let row = RampSmoothTable.rows(
            calls: [smooth(0, 0.5), set(2000)], sliders: [slider(-5, 0.5), slider(10, 1.0), slider(1800, 0.2)], transitions: []
        )[0]
        #expect(row.sliderEnd == 1.0)
        #expect(row.rampMs == 0)
    }

    @Test("슬라이더 기록이 없으면 직전·끝 값이 비어 있다")
    func noSliders() {
        let row = RampSmoothTable.rows(calls: [smooth(100, 0.5)], sliders: [], transitions: [])[0]
        #expect(row.sliderBefore == nil && row.sliderEnd == nil && row.rampMs == nil)
    }

    @Test("표 글: 값이 없는 칸은 -")
    func text() {
        let full = RampSmoothTableRow(
            tMs: 100, label: "delta-single", delta: -0.0625, sliderBefore: 0.5, logFrom: 0.5, logTo: 0.4375, sliderEnd: 0.4375, rampMs: 80
        )
        #expect(RampSmoothTable.line(full) == "| 100.0 | delta-single | -0.0625 | 0.5000 | 0.500000 | 0.437500 | 0.4375 | 80.0 |")
        let empty = RampSmoothTableRow(
            tMs: 100, label: "x", delta: 0.0625, sliderBefore: nil, logFrom: nil, logTo: nil, sliderEnd: nil, rampMs: nil
        )
        #expect(RampSmoothTable.line(empty) == "| 100.0 | x | 0.0625 | - | - | - | - | - |")
        let lines = RampSmoothTable.lines([full])
        #expect(lines.first == "## Smooth 호출별 (1개)")
        #expect(lines.contains(RampSmoothTable.header) && lines.contains(RampSmoothTable.separator))
        #expect(lines.last == RampSmoothTable.line(full))
    }
}
