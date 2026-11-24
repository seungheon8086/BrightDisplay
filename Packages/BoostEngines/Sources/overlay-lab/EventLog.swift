import BoostEngines
import Foundation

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

/// events.csv 파일. 한 줄씩 바로 쓴다(버퍼에 쌓지 않음). 줄 끝은 LF다.
final class EventLogFile {
    enum OpenError: Error, CustomStringConvertible {
        case alreadyExists(String)
        case cannotCreate(String, underlying: String)

        var description: String {
            switch self {
            case .alreadyExists(let path): "이미 있는 기록 파일은 덮어쓰지 않는다: \(path)"
            case .cannotCreate(let path, let underlying): "기록 파일을 만들 수 없다: \(path) (\(underlying))"
            }
        }
    }

    let url: URL
    private let handle: FileHandle
    private let formatter = TimestampFormatter()

    /// 폴더를 만들고 events.csv를 새로 연 뒤 헤더를 쓴다. 파일이 이미 있으면 거부한다.
    init(folder: URL) throws(OpenError) {
        url = folder.appendingPathComponent("events.csv")
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: url.path) else { throw .alreadyExists(url.path) }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw .cannotCreate(url.path, underlying: error.localizedDescription)
        }
        guard fileManager.createFile(atPath: url.path, contents: nil),
              let handle = FileHandle(forWritingAtPath: url.path)
        else {
            throw .cannotCreate(url.path, underlying: "파일을 열지 못했다")
        }
        self.handle = handle
        do {
            try handle.write(contentsOf: Data((EventRow.header + "\n").utf8))
        } catch {
            throw .cannotCreate(url.path, underlying: error.localizedDescription)
        }
    }

    func write(_ row: EventRow) throws {
        try handle.write(contentsOf: Data((row.line(formatter: formatter) + "\n").utf8))
    }
}
