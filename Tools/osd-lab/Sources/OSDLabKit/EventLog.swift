import Foundation

/// `~/bright-data/osd-lab/<YYYYMMDD-HHMMSS>/events.csv`. 한 줄씩 바로 쓴다(버퍼에 쌓지 않음). 저장소에는 올리지 않는다(Apple UI 캡처 포함).
final class EventLog {
    static let columns = ["time", "event", "frame", "layer", "mode", "accessibility", "style", "diff", "detail"]

    struct Row {
        var event: String
        var frame: CGRect?
        var layer: Int?
        var mode: String = ""
        var accessibility: String = ""
        var style: String = ""
        var diff: String = ""
        var detail: String = ""
    }

    let folder: URL
    let url: URL
    private let handle: FileHandle
    private let formatter = ISO8601DateFormatter()

    enum OpenError: Error, CustomStringConvertible {
        case cannotCreate(String)
        var description: String {
            switch self { case .cannotCreate(let reason): "기록 파일을 만들 수 없다: \(reason)" }
        }
    }

    init(folder: URL) throws(OpenError) {
        self.folder = folder
        url = folder.appendingPathComponent("events.csv")
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        let manager = FileManager.default
        guard !manager.fileExists(atPath: url.path) else { throw .cannotCreate("이미 있는 기록 파일은 덮어쓰지 않는다: \(url.path)") }
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw .cannotCreate("\(url.path) (\(error.localizedDescription))")
        }
        guard manager.createFile(atPath: url.path, contents: nil), let handle = FileHandle(forWritingAtPath: url.path) else {
            throw .cannotCreate("\(url.path) (파일을 열지 못했다)")
        }
        self.handle = handle
        do {
            try handle.write(contentsOf: Data((Self.csvLine(Self.columns) + "\n").utf8))
        } catch {
            throw .cannotCreate("\(url.path) (\(error.localizedDescription))")
        }
    }

    static func defaultFolder(now: Date) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("bright-data/osd-lab/\(formatter.string(from: now))", isDirectory: true)
    }

    func write(_ row: Row, time: Date = Date()) throws {
        let frameText = row.frame.map { Self.text(of: $0) } ?? ""
        let fields = [
            formatter.string(from: time), row.event, frameText, row.layer.map(String.init) ?? "",
            row.mode, row.accessibility, row.style, row.diff, row.detail,
        ]
        try handle.write(contentsOf: Data((Self.csvLine(fields) + "\n").utf8))
    }

    /// 틀을 "x y w h"(pt, 소수 둘째 자리)로.
    static func text(of frame: CGRect) -> String {
        String(format: "%.2f %.2f %.2f %.2f", frame.minX, frame.minY, frame.width, frame.height)
    }

    /// 쉼표·따옴표·줄바꿈이 든 칸만 따옴표로 감싼다 (RFC 4180).
    static func csvLine(_ fields: [String]) -> String {
        fields.map { field in
            guard field.contains(where: { ",\"\n\r".contains($0) }) else { return field }
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: ",")
    }
}
