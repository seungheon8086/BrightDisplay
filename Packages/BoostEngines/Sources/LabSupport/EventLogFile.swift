import Foundation

/// events.csv 파일. 한 줄씩 바로 쓴다(버퍼에 쌓지 않음). 줄 끝은 LF다.
/// 열 구성과 줄 만들기는 도구마다 다르고(overlay-lab `EventRow`, direct-lab `DirectEventRow`), 파일 쓰기만 함께 쓴다.
package final class EventLogFile {
    package enum OpenError: Error, CustomStringConvertible {
        case alreadyExists(String)
        case cannotCreate(String, underlying: String)

        package var description: String {
            switch self {
            case .alreadyExists(let path): "이미 있는 기록 파일은 덮어쓰지 않는다: \(path)"
            case .cannotCreate(let path, let underlying): "기록 파일을 만들 수 없다: \(path) (\(underlying))"
            }
        }
    }

    package let url: URL
    /// time 열을 쓰는 형식. 줄을 만드는 쪽이 이것으로 시각을 글로 바꾼다.
    package let formatter = TimestampFormatter()
    private let handle: FileHandle

    /// 폴더를 만들고 events.csv를 새로 연 뒤 헤더를 쓴다. 파일이 이미 있으면 거부한다.
    package init(folder: URL, columns: [String]) throws(OpenError) {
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
            try handle.write(contentsOf: Data((csvLine(columns) + "\n").utf8))
        } catch {
            throw .cannotCreate(url.path, underlying: error.localizedDescription)
        }
    }

    /// 만들어 둔 한 줄(줄바꿈 없이)을 바로 쓴다.
    package func write(line: String) throws {
        try handle.write(contentsOf: Data((line + "\n").utf8))
    }

    /// `~/bright-data/<tool>/<YYYYMMDD-HHMMSS>/`
    package static func defaultFolder(tool: String, now: Date) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("bright-data/\(tool)/\(formatter.string(from: now))", isDirectory: true)
    }
}
