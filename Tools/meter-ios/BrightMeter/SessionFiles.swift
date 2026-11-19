import Foundation
import MeterCore

struct MeterError: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

struct SessionFiles {
    static let documents = URL.documentsDirectory
    let folder: URL
    let clock = MeterClock()

    init(name: String, report: Data) throws {
        guard !name.isEmpty, ![".", ".."].contains(name), !name.contains("/"), !name.utf8.contains(0) else {
            throw MeterError("세션 이름은 폴더 이름 한 개로 입력하세요.")
        }
        let manager = FileManager.default
        let staging = manager.temporaryDirectory.appending(component: UUID().uuidString)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { if manager.fileExists(atPath: staging.path) { try? manager.removeItem(at: staging) } }
        try manager.createDirectory(at: staging.appending(component: "dng"), withIntermediateDirectories: false)
        try report.write(to: staging.appending(component: "device.json"))
        try Data((csvLine(CaptureCSV.columns) + "\r\n").utf8).write(to: staging.appending(component: "captures.csv"))
        try Data("time,event,detail\r\n".utf8).write(to: staging.appending(component: "events.csv"))
        while true {
            let unique = availableSessionName(name) { manager.fileExists(atPath: Self.documents.appending(component: $0).path) }
            let destination = Self.documents.appending(component: unique, directoryHint: .isDirectory)
            do {
                try manager.moveItem(at: staging, to: destination)
                folder = destination
                break
            } catch let error as CocoaError where error.code == .fileWriteFileExists { continue }
        }
    }

    func event(_ name: String, _ fields: [(String, String)] = []) throws {
        let detail = fields.map { key, value in key + "=" + value.replacingOccurrences(of: ";", with: ",") }
            .joined(separator: ";")
        try append(csvLine([clock.string(Date()), name, detail]), to: "events.csv")
    }

    func capture(_ fields: [String: String]) throws {
        try append(CaptureCSV.line(fields), to: "captures.csv")
    }

    private func append(_ row: String, to name: String) throws {
        let handle = try FileHandle(forWritingTo: folder.appending(component: name))
        defer { try? handle.close() }
        let previousEnd = try handle.seekToEnd()
        do {
            try handle.write(contentsOf: Data((row + "\r\n").utf8))
            try handle.synchronize()
        } catch {
            try? handle.truncate(atOffset: previousEnd)
            try? handle.synchronize()
            throw error
        }
    }

    static func shareArchive(folder: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            var coordinationError: NSError?
            var copyResult: Result<URL, Error>?
            NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zip in
                copyResult = Result {
                    let manager = FileManager.default
                    let destination = manager.temporaryDirectory.appending(component: UUID().uuidString)
                    try manager.createDirectory(at: destination, withIntermediateDirectories: false)
                    let archive = destination.appending(component: folder.lastPathComponent + ".zip")
                    try manager.copyItem(at: zip, to: archive)
                    return archive
                }
            }
            if let coordinationError { throw coordinationError }
            guard let copyResult else { throw MeterError("공유 파일을 만들지 못했습니다.") }
            return try copyResult.get()
        }.value
    }
}
