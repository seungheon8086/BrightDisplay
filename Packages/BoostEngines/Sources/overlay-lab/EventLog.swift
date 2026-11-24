import BoostEngines
import Foundation
import LabSupport

/// events.csv의 사건 종류 (#22)
enum LabEvent: String, CaseIterable {
    case start, apply, edr, reset, error, timeout, hotkey, signal, extend, quit
    /// `status` 명령 (Claude 제안 3)
    case status
    /// `NSApplicationDidChangeScreenParametersNotification`이 왔을 때 (Claude 제안 4)
    case screenParams = "screen_params"
    /// 오버레이가 켜진 동안 1초마다 (Claude 제안 4)
    case sample
    /// `note <글>` 명령: 사용자가 눈으로 본 것을 기록한다.
    case note
}

/// NSScreen의 EDR 값 세 개. lab이 직접 읽는다(엔진은 이 값을 공개하지 않는다).
struct ScreenEDR: Equatable {
    var current: Double
    var potential: Double
    var reference: Double
}

/// events.csv 한 줄
struct EventRow: Equatable {
    static let columns = [
        "time", "event", "target_nits", "factor",
        "edr_path", "headroom_mode", "compositing", "area", "filter_on", "reveal", "inset", "redraw", "content",
        "screen_edr_current", "screen_edr_potential", "screen_edr_reference",
        "detail",
    ]
    static var header: String { csvLine(columns) }

    var time: Date
    var event: LabEvent
    /// 명령이 요청한 값(apply·edr·error), 또는 켜져 있을 때의 현재 값(sample·status·screen_params). 없으면 빈 칸
    var targetNits: Double?
    var factor: Double?
    var configuration: OverlayConfiguration
    var content: OverlayConfiguration.Content?
    /// 내장 화면이 없으면 nil(빈 칸)
    var screen: ScreenEDR?
    var detail: String = ""

    func line(formatter: TimestampFormatter) -> String {
        csvLine([
            formatter.string(from: time),
            event.rawValue,
            Self.number(targetNits),
            Self.number(factor),
            configuration.path.rawValue,
            configuration.headroom.rawValue,
            configuration.compositing.rawValue,
            configuration.area.rawValue,
            configuration.filterOn.rawValue,
            configuration.reveal.rawValue,
            configuration.insetArgument,
            configuration.redraw.rawValue,
            content?.rawValue ?? "",
            Self.number(screen?.current),
            Self.number(screen?.potential),
            Self.number(screen?.reference),
            detail,
        ])
    }

    /// Swift 기본 표기(왕복 가능한 가장 짧은 십진수). NaN·∞는 nan, inf, -inf로 쓰며 Python float()가 읽는다.
    static func number(_ value: Double?) -> String {
        value.map { "\($0)" } ?? ""
    }
}

extension EventLogFile {
    /// overlay-lab의 헤더로 연다.
    convenience init(folder: URL) throws(OpenError) {
        try self.init(folder: folder, columns: EventRow.columns)
    }

    func write(_ row: EventRow) throws {
        try write(line: row.line(formatter: formatter))
    }
}
