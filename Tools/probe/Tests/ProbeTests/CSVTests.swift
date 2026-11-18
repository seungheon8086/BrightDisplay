import Foundation
import Testing
@testable import probe

@Suite("CSV 한 줄 만들기")
struct CSVTests {
    let layout = CSVLayout(columns: ["ds.A", "screen.B", "cbd.C"])

    @Test("헤더는 time 다음에 열 순서대로")
    func header() {
        #expect(layout.header == "time,ds.A,screen.B,cbd.C")
    }

    @Test("값의 순서와 상관없이 헤더의 열 순서로 쓴다")
    func followsHeaderOrder() {
        let values: [String: ProbeValue] = ["cbd.C": .integer(3), "ds.A": .integer(1), "screen.B": .integer(2)]
        #expect(layout.line(time: "T", values: values) == "T,1,2,3")
    }

    @Test("값이 없는 열은 빈 칸으로 남는다 (가운데, 끝, 전부)")
    func keepsEmptyFields() {
        #expect(layout.line(time: "T", values: ["ds.A": .integer(1), "cbd.C": .integer(3)]) == "T,1,,3")
        #expect(layout.line(time: "T", values: ["ds.A": .integer(1)]) == "T,1,,")
        #expect(layout.line(time: "T", values: [:]) == "T,,,")
    }

    @Test("헤더에 없는 열의 값은 쓰지 않는다")
    func ignoresUnknownColumns() {
        #expect(layout.line(time: "T", values: ["ds.A": .integer(1), "other.X": .integer(9)]) == "T,1,,")
    }

    @Test(
        "소수는 반올림하지 않고, 다시 읽으면 같은 값이 된다",
        arguments: [
            0.8749999403953552, 0.1, 1.0 / 3.0, 472.82748413085938, 1.2000000476837158,
            1600.0, 1e-7, 123456789.123456789, -0.0, Double.leastNonzeroMagnitude, Double.greatestFiniteMagnitude,
        ]
    )
    func realRoundTrips(value: Double) throws {
        let text = layout.line(time: "T", values: ["ds.A": .real(value)])
            .split(separator: ",", omittingEmptySubsequences: false)[1]
        let parsed = try #require(Double(text))
        #expect(parsed.bitPattern == value.bitPattern)
    }

    @Test("float 값을 Double로 바꿔 써도 자릿수가 줄지 않는다")
    func floatValueIsExact() {
        let float: Float = 0.87499994
        #expect(ProbeValue.real(Double(float)).text == "0.8749999403953552")
    }

    @Test("자주 쓰는 소수 글자")
    func realText() {
        #expect(ProbeValue.real(0.8749999403953552).text == "0.8749999403953552")
        #expect(ProbeValue.real(1600).text == "1600.0")
        #expect(ProbeValue.real(0.1).text == "0.1")
    }

    @Test("불값은 true/false, 정수는 그대로, 데이터는 16진수")
    func otherValueText() {
        #expect(ProbeValue.bool(true).text == "true")
        #expect(ProbeValue.bool(false).text == "false")
        #expect(ProbeValue.integer(27_877_728).text == "27877728")
        #expect(ProbeValue.integer(-91).text == "-91")
        #expect(ProbeValue.data(Data([0x00, 0x00, 0xf4, 0x01])).text == "0000f401")
        #expect(ProbeValue.data(Data()).text == "")
    }

    @Test("쉼표·따옴표·줄바꿈이 든 칸만 따옴표로 감싼다")
    func quotesSpecialFields() {
        #expect(csvLine(["a,b", "say \"hi\"", "x\ny", "x\r\ny", "plain"]) == "\"a,b\",\"say \"\"hi\"\"\",\"x\ny\",\"x\r\ny\",plain")
    }

    @Test("time 열: ISO 8601, 밀리초, 지역 시간대")
    func timestamp() throws {
        let seoul = try #require(TimeZone(secondsFromGMT: 9 * 3600))
        let formatter = TimestampFormatter(timeZone: seoul)
        #expect(formatter.string(from: Date(timeIntervalSince1970: 1_794_979_805.125)) == "2026-11-18T14:30:05.125+09:00")
    }
}
