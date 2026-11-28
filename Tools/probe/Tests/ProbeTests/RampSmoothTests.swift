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

@Suite("ramp-smooth 칸 값")
struct RampSmoothSlotTests {
    @Test("0–16칸만 만들 수 있다", arguments: [-1, 17, 100, Int.min])
    func outOfRange(k: Int) {
        #expect(RampSmoothSlot(k) == nil)
    }

    @Test("k/16 값이 Float로 정확하다")
    func exactValues() {
        for k in 0...16 {
            let slot = RampSmoothSlot(k)
            #expect(slot?.value == Float(k) / 16)
            // 16배 하면 정수로 돌아온다(2의 거듭제곱 분모라 반올림 오차가 없다).
            #expect(slot.map { $0.value * 16 == Float(k) } == true)
        }
        #expect(RampSmoothSlot(0)?.value == 0)
        #expect(RampSmoothSlot(8)?.value == 0.5)
        #expect(RampSmoothSlot(16)?.value == 1)
        #expect(RampSmoothSlot(9)?.text == "9/16")
    }

    @Test("가장 가까운 칸: 읽은 값을 칸으로, 범위 밖은 끝 칸")
    func nearest() {
        #expect(RampSmoothSlot.nearest(toSlider: 0.5).k == 8)
        #expect(RampSmoothSlot.nearest(toSlider: 0.53).k == 8)
        #expect(RampSmoothSlot.nearest(toSlider: 0.57).k == 9)
        #expect(RampSmoothSlot.nearest(toSlider: 1.0).k == 16)
        #expect(RampSmoothSlot.nearest(toSlider: 1.7).k == 16)
        #expect(RampSmoothSlot.nearest(toSlider: -0.2).k == 0)
    }
}

@Suite("ramp-smooth 순서 펼치기")
struct RampSmoothPlanTests {
    private func shape(_ step: RampSmoothStep) -> [String] {
        step.calls.map { "\(Int($0.offsetMs)) \($0.function == .smooth ? "smooth" : "set") \($0.slot.text)" }
    }

    @Test("1 smooth-single: Smooth 9 → 8 → 9 → 8, 호출 사이 2초")
    func smoothSingle() {
        #expect(shape(RampSmoothPlan.smoothSingle) == [
            "0 smooth 9/16", "2000 smooth 8/16", "4000 smooth 9/16", "6000 smooth 8/16",
        ])
    }

    @Test("2 smooth-hold: 0·500ms 뒤 33ms마다 9…15/16(7번), 2초 뒤 같은 방식으로 14…8/16(7번)")
    func smoothHold() {
        #expect(shape(RampSmoothPlan.smoothHold) == [
            "0 smooth 9/16", "500 smooth 10/16", "533 smooth 11/16", "566 smooth 12/16",
            "599 smooth 13/16", "632 smooth 14/16", "665 smooth 15/16",
            "2665 smooth 14/16", "3165 smooth 13/16", "3198 smooth 12/16", "3231 smooth 11/16",
            "3264 smooth 10/16", "3297 smooth 9/16", "3330 smooth 8/16",
        ])
        #expect(RampSmoothPlan.smoothHold.calls.allSatisfy { $0.function == .smooth })
    }

    @Test("누르고 있기 시각: 0, 500, 그 뒤 33ms 간격")
    func holdOffsets() {
        #expect(RampSmoothPlan.holdOffsets(count: 0) == [])
        #expect(RampSmoothPlan.holdOffsets(count: 1) == [0])
        #expect(RampSmoothPlan.holdOffsets(count: 3) == [0, 500, 533])
    }

    @Test("3 set-single: 비교용 Set 9 → 8")
    func setSingle() {
        #expect(shape(RampSmoothPlan.setSingle) == ["0 set 9/16", "2000 set 8/16"])
    }

    @Test("전체 시각표: 준비 1초 뒤, 3초 기다림, 동작 사이 2초")
    func schedule() {
        let calls = RampSmoothPlan.schedule()
        // 준비 + 4 + 14 + 2
        #expect(calls.count == 1 + 4 + 14 + 2)
        #expect(calls.first == RampSmoothCall(offsetMs: 1000, function: .set, slot: RampSmoothSlot(8)!, label: "prepare"))
        // smooth-single은 준비 1000 + 3000 = 4000에 시작한다.
        #expect(calls[1].offsetMs == 4000 && calls[1].label == "smooth-single")
        #expect(calls[4].offsetMs == 10000)
        // smooth-hold는 마지막 호출(10000) 2초 뒤 12000에 시작한다.
        #expect(calls[5].offsetMs == 12000 && calls[5].label == "smooth-hold-up")
        // set-single은 smooth-hold의 마지막 호출(15330) 2초 뒤 17330에 시작한다.
        let setCalls = calls.filter { $0.label == "set-single" }
        #expect(setCalls.map(\.offsetMs) == [17330, 19330])
        #expect(RampSmoothPlan.lastCallMs == 19330)
    }

    @Test("호출은 시각 순서이고, 쓰는 값은 모두 0–1의 k/16 칸이며, 함수는 Set과 Smooth뿐이다")
    func safety() {
        let calls = RampSmoothPlan.schedule()
        #expect(zip(calls, calls.dropFirst()).allSatisfy { $0.offsetMs <= $1.offsetMs })
        for call in calls {
            #expect((0...1).contains(call.slot.value))
            #expect(call.slot.value * 16 == Float(call.slot.k))
            #expect([RampSmoothFunction.set, .smooth].contains(call.function))
        }
        #expect(RampSmoothFunction.set.rawValue == "DisplayServicesSetBrightness")
        #expect(RampSmoothFunction.smooth.rawValue == "DisplayServicesSetBrightnessSmooth")
    }

    @Test("기록 시간: 마지막 호출 + 쉼 2초 = 되돌림, + 꼬리 2초를 올림")
    func duration() {
        #expect(RampSmoothPlan.restoreMs == 21330)
        #expect(RampSmoothPlan.recordSeconds == 24)
        #expect(RampSmoothPlan.analysisStartMs == 4000)
    }
}

@Suite("ramp-smooth 기록 글")
struct RampSmoothReportTests {
    @Test("calls.csv 줄: 시작 시각, 함수 이름, 값, 반환값, 걸린 마이크로초, 이름")
    func csv() {
        let clock = RampClock(startNs: 1_000_000_000, startEpochMicroseconds: 0, timeZone: TimeZone(identifier: "UTC")!)
        let record = RampSmoothRecord(
            startNs: 1_004_500_000, endNs: 1_004_750_000, function: .smooth, value: 0.5625, status: 0, label: "smooth-single"
        )
        #expect(RampSmoothCSV.header == "t_ms,wall,function,value,status,call_us,label")
        #expect(RampSmoothCSV.line(record, clock: clock)
            == "4.5,1970-01-01 00:00:00.004500,DisplayServicesSetBrightnessSmooth,0.5625,0,250,smooth-single")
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
        // 값이 같아도 호출이 실패했으면 확인됨이 아니다.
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
