import BoostEngines
import Foundation
import LabSupport
import Testing
@testable import overlay_lab

/// 테스트 5-1. events.csv 한 줄 만들기
@Suite("events.csv 한 줄")
struct EventRowTests {
    let formatter = TimestampFormatter(timeZone: TimeZone(secondsFromGMT: 9 * 3600)!)
    /// 2026-11-24T14:30:05.250+09:00 (0.25초는 이진수로 정확하다)
    let time = Date(timeIntervalSince1970: 1_795_498_205.25)

    @Test("헤더는 Issue의 열 순서다")
    func header() {
        #expect(EventRow.header == "time,event,target_nits,factor,edr_path,headroom_mode,compositing,area,"
            + "filter_on,reveal,inset,redraw,content,screen_edr_current,screen_edr_potential,screen_edr_reference,detail")
    }

    @Test("모든 칸을 채운 줄")
    func fullRow() {
        let row = EventRow(
            time: time, event: .apply, targetNits: 625, factor: 1.25,
            configuration: OverlayConfiguration(), content: .factor,
            screen: ScreenEDR(current: 1.2, potential: 16, reference: 0), detail: "메모"
        )
        #expect(row.line(formatter: formatter)
            == "2026-11-24T14:30:05.250+09:00,apply,625.0,1.25,metal,match,multiply,full,root,immediate,0,once,factor,1.2,16.0,0.0,메모")
    }

    @Test("시험 옵션 열은 설정 값을 그대로 쓴다")
    func variantColumns() {
        let configuration = OverlayConfiguration(filterOn: .sublayer, reveal: .deferred, inset: true)
        let row = EventRow(time: time, event: .reset, configuration: configuration)
        #expect(row.line(formatter: formatter)
            == "2026-11-24T14:30:05.250+09:00,reset,,,metal,match,multiply,full,sublayer,deferred,1,once,,,,,")
    }

    @Test("값이 없는 칸은 빈 칸, 설정 열은 늘 채운다")
    func emptyColumns() {
        let configuration = OverlayConfiguration(path: .layer, headroom: .unset, compositing: .over, area: .left)
        let row = EventRow(time: time, event: .reset, configuration: configuration)
        #expect(row.line(formatter: formatter) == "2026-11-24T14:30:05.250+09:00,reset,,,layer,unset,over,left,root,immediate,0,once,,,,,")
    }

    @Test("사건 이름: Issue 목록, Claude 제안 3·4, note")
    func eventNames() {
        #expect(LabEvent.allCases.map(\.rawValue) == [
            "start", "apply", "edr", "reset", "error", "timeout", "hotkey", "signal", "extend", "quit",
            "status", "screen_params", "sample", "note",
        ])
        #expect(OverlayConfiguration.Content.headroomOnly.rawValue == "headroom-only")
    }

    @Test("시험 옵션의 원시값은 시작 인자 값이다")
    func variantRawValues() {
        #expect(OverlayConfiguration.FilterTarget.allCases.map(\.rawValue) == ["root", "sublayer"])
        #expect(OverlayConfiguration.Reveal.allCases.map(\.rawValue) == ["immediate", "deferred"])
        #expect(OverlayConfiguration().insetArgument == "0")
        #expect(OverlayConfiguration(inset: true).insetArgument == "1")
    }

    @Test("redraw 열은 inset 다음에 설정 값을 그대로 쓴다")
    func redrawColumn() {
        let row = EventRow(time: time, event: .sample, configuration: OverlayConfiguration(redraw: .burst), detail: "draws=3 skipped=0")
        #expect(row.line(formatter: formatter)
            == "2026-11-24T14:30:05.250+09:00,sample,,,metal,match,multiply,full,root,immediate,0,burst,,,,,draws=3 skipped=0")
    }

    @Test("NaN·∞는 Python float()가 읽는 nan, inf, -inf로 쓴다")
    func specialNumbers() {
        #expect(EventRow.number(.nan) == "nan")
        #expect(EventRow.number(.infinity) == "inf")
        #expect(EventRow.number(-.infinity) == "-inf")
        #expect(EventRow.number(nil) == "")
        #expect(EventRow.number(1000.0.nextUp) == "1000.0000000000001")
    }

    @Test("note 사건의 글에 쉼표·따옴표가 있으면 따옴표로 감싼다")
    func noteDetail() {
        let row = EventRow(time: time, event: .note, configuration: OverlayConfiguration(), detail: "white, \"brief\"")
        #expect(row.line(formatter: formatter).hasSuffix(",\"white, \"\"brief\"\"\""))
    }

    @Test("쉼표·따옴표·줄바꿈이 든 detail은 따옴표로 감싼다")
    func quotesDetail() {
        let row = EventRow(time: time, event: .error, configuration: OverlayConfiguration(), detail: "a,\"b\"\nc")
        #expect(row.line(formatter: formatter).hasSuffix(",\"a,\"\"b\"\"\nc\""))
    }
}
