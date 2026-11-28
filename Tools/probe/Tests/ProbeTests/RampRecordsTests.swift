import Foundation
import Testing
@testable import probe

@Suite("ramp 줄 기록 규칙")
struct RampRecordsTests {
    /// 값을 차례로 넣어 줄로 쓸지 여부를 모은다. (`#expect` 안에서는 mutating 함수를 부를 수 없다)
    private func decisions<Value: Equatable>(_ values: [Value]) -> [Bool] {
        var filter = ChangeOnlyFilter<Value>()
        return values.map { filter.shouldWrite($0) }
    }

    @Test("바뀔 때만 쓴다: 첫 값은 쓰고 같은 값은 건너뛴다")
    func changeOnly() {
        #expect(decisions([5, 5, 5, 6, 5]) == [true, false, false, true, true])
    }

    @Test("읽기 값 전체를 비교한다: cap만 바뀌어도 쓴다")
    func capChangeIsWritten() {
        let a = RampLevelReading(levelRaw: 100, capRaw: 200, error: nil)
        let b = RampLevelReading(levelRaw: 100, capRaw: 300, error: nil)
        #expect(decisions([a, a, b]) == [true, false, true])
    }

    @Test("오류는 줄로 남기되 같은 오류가 이어지면 한 줄, 값으로 돌아오면 다시 쓴다")
    func errorRows() {
        let ok = RampLevelReading(levelRaw: 100, capRaw: 200, error: nil)
        let bad = RampLevelReading(levelRaw: nil, capRaw: nil, error: "읽을 수 없음")
        let other = RampLevelReading(levelRaw: nil, capRaw: nil, error: "다른 이유")
        #expect(decisions([ok, bad, bad, other, ok]) == [true, true, false, true, true])
    }

    @Test("16.16 고정소수점: 65536으로 나누면 nit")
    func fixedPoint() {
        #expect(RampLevelReading.nits(fromRaw: 0) == 0)
        #expect(RampLevelReading.nits(fromRaw: 65536) == 1)
        #expect(RampLevelReading.nits(fromRaw: 500 * 65536) == 500)
        #expect(RampLevelReading.nits(fromRaw: 0x01F4_8000) == 500.5)
        #expect(RampLevelReading.nits(fromRaw: 1) == 1.0 / 65536)
        #expect(RampLevelReading(levelRaw: 1000 * 65536, capRaw: nil, error: nil).levelNits == 1000)
        #expect(RampLevelReading(levelRaw: nil, capRaw: nil, error: nil).levelNits == nil)
    }

    // 2026-11-28 14:30:05.123456 UTC = 1795876205.123456초
    private let utcClock = RampClock(
        startNs: 1_000_000_000, startEpochMicroseconds: 1_795_876_205_123_456, timeZone: TimeZone(identifier: "UTC")!
    )

    @Test("t_ms는 시작을 0으로 한 ms(소수 첫째 자리)")
    func tMs() {
        #expect(utcClock.tMsText(1_000_000_000) == "0.0")
        #expect(utcClock.tMsText(1_004_000_000) == "4.0")
        #expect(utcClock.tMsText(1_000_000_000 + 12_345_678) == "12.3")
        #expect(utcClock.tMsText(990_000_000) == "-10.0")
    }

    @Test("wall은 벽시계 마이크로초 (시작 짝에서 차이로 계산)")
    func wall() {
        #expect(utcClock.wallText(1_000_000_000) == "2026-11-28 14:30:05.123456")
        #expect(utcClock.wallText(1_000_000_000 + 4_000_000) == "2026-11-28 14:30:05.127456")
        // 초가 넘어가는 곳
        #expect(utcClock.wallText(1_000_000_000 + 877_000_000) == "2026-11-28 14:30:06.000456")
        // 시작보다 앞
        #expect(utcClock.wallText(1_000_000_000 - 123_456_000) == "2026-11-28 14:30:05.000000")
        #expect(utcClock.wallText(1_000_000_000 - 123_457_000) == "2026-11-28 14:30:04.999999")
    }

    @Test("wall은 지역 시간대로 쓴다")
    func wallTimeZone() {
        let seoul = RampClock(startNs: 0, startEpochMicroseconds: 1_795_876_205_000_000, timeZone: TimeZone(identifier: "Asia/Seoul")!)
        #expect(seoul.wallText(0) == "2026-11-28 23:30:05.000000")
    }

    @Test("levels.csv 줄: 값, 오류 줄")
    func levelLines() {
        let row = RampLevelRow(ns: 1_008_000_000, reading: RampLevelReading(levelRaw: 500 * 65536, capRaw: 1000 * 65536, error: nil))
        #expect(RampCSV.levelLine(row, clock: utcClock) == "8.0,2026-11-28 14:30:05.131456,32768000,500.0,65536000,1000.0,")
        let failed = RampLevelRow(ns: 1_000_000_000, reading: RampLevelReading(levelRaw: nil, capRaw: nil, error: "읽을 수 없음, 키 없음"))
        #expect(RampCSV.levelLine(failed, clock: utcClock) == "0.0,2026-11-28 14:30:05.123456,,,,,\"읽을 수 없음, 키 없음\"")
    }

    @Test("slider.csv와 keys.csv 줄")
    func otherLines() {
        let slider = RampSliderRow(ns: 1_020_000_000, reading: RampSliderReading(value: 0.5, error: nil))
        #expect(RampCSV.sliderLine(slider, clock: utcClock) == "20.0,2026-11-28 14:30:05.143456,0.5,")
        let event = RampKeyEvent(key: .up, state: .down, isRepeat: true, modifiers: RampKeyModifiers(option: true, shift: true))
        #expect(RampCSV.keyLine(RampKeyRecord(ns: 1_000_000_000, kind: .key(event)), clock: utcClock)
            == "0.0,2026-11-28 14:30:05.123456,up,down,true,opt+shift")
        #expect(RampCSV.keyLine(RampKeyRecord(ns: 1_000_000_000, kind: .tapReenabled), clock: utcClock)
            == "0.0,2026-11-28 14:30:05.123456,tap-reenabled,,,")
    }

    @Test("로그 줄 수는 JSON 줄만 센다")
    func logLines() {
        let text = "Filtering the log data using \"...\"\n{\"a\":1}\n{\"a\":2}\n\n"
        #expect(countNDJSONLines(in: Data(text.utf8)) == 2)
        #expect(countNDJSONLines(in: Data()) == 0)
    }
}
