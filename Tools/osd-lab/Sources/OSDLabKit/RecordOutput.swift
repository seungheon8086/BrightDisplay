import CoreGraphics
import Foundation

/// 날 기록(`RecordSession.Raw`)을 정규화·요약해 파일로 쓴다. 쓰는 곳은 `~/bright-data/osd-lab/<시각>/record-NNN/` 아래뿐이다(저장소에는 쓰지 않는다).
struct RecordResult: Sendable {
    var rows: [RecordFrameRow]
    var baseline: PixelImage?
    var images: [Int: PixelImage]
    var windowRows: [WindowLogRow]
    var keyEvents: [RecordKeyEvent]
    var summaryLines: [String]
    /// 연속 구간(간격 100ms 이하) 프레임 간격 중앙값으로 잰 fps. 연속 구간이 없으면 nil
    var burstFPS: Double?
}

enum RecordOutput {
    static func build(_ raw: RecordSession.Raw) -> RecordResult {
        var rows = raw.captured.rows
        let endMs = MachClock.milliseconds(raw.endNs, since: raw.startNs)
        let plateaus = RecordFrameRow.normalize(&rows, endMs: endMs)
        let keyEvents = raw.keys.records.map {
            RecordKeyEvent(tMs: MachClock.milliseconds($0.ns, since: raw.startNs), event: $0.event)
        }
        let offsets = raw.keys.records.map { Double(Int64(bitPattern: $0.eventNs &- $0.ns)) / 1_000_000 }
        let readyMs = raw.readyNs.map { MachClock.milliseconds($0, since: raw.startNs) } ?? 0
        let input = RecordSummaryInput(
            seconds: raw.seconds, stripes: raw.stripes, frames: rows,
            windowSamples: raw.windows.samples, windowPollTimes: raw.windows.pollTimes,
            keys: keyEvents, readyMs: readyMs, endMs: endMs,
            tapPlacement: raw.tapPlacement,
            tapReenabledMs: raw.keys.reenabledNs.map { MachClock.milliseconds($0, since: raw.startNs) },
            idleFrames: raw.captured.idle, mismatchedFrames: raw.captured.mismatched,
            pngCount: raw.captured.images.count, pngLimitReached: raw.captured.pngLimitReached,
            glassPlateau: plateaus.glass, contentPlateau: plateaus.content, stripePlateau: plateaus.stripe,
            keyClockOffsetMs: RecordSummary.median(offsets)
        )
        let times = rows.map(\.tMs)
        let burst = zip(times.dropFirst(), times).map { $0 - $1 }.filter { $0 <= 100 && $0 > 0 }
        return RecordResult(
            rows: rows, baseline: raw.captured.baseline, images: raw.captured.images,
            windowRows: raw.windows.rows, keyEvents: keyEvents, summaryLines: RecordSummary.lines(input),
            burstFPS: RecordSummary.median(burst).map { 1000 / $0 }
        )
    }

    static func windowsCSV(_ rows: [WindowLogRow]) -> String {
        ([EventLog.csvLine(WindowLogRow.columns)] + rows.map(\.csv)).joined(separator: "\n") + "\n"
    }

    static func keysCSV(_ events: [RecordKeyEvent]) -> String {
        let lines = events.map {
            EventLog.csvLine([RecordFormat.ms($0.tMs), "brightness-\($0.event.key.rawValue)", $0.event.state.rawValue, $0.event.isRepeat ? "1" : "0"])
        }
        return ([EventLog.csvLine(["t_ms", "key", "state", "repeat"])] + lines).joined(separator: "\n") + "\n"
    }

    static func framesCSV(_ rows: [RecordFrameRow]) -> String {
        ([EventLog.csvLine(RecordFrameRow.columns)] + rows.map(\.csv)).joined(separator: "\n") + "\n"
    }

    /// `folder`(없으면 만든다) 아래에 windows.csv, keys.csv, frames.csv, summary.txt, baseline.png, frames/NNNN.png를 쓴다.
    /// 이미 있는 폴더는 덮어쓰지 않는다.
    static func write(_ result: RecordResult, to folder: URL) throws {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: folder.path) else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: folder.path])
        }
        let frames = folder.appendingPathComponent("frames", isDirectory: true)
        try manager.createDirectory(at: frames, withIntermediateDirectories: true)
        try windowsCSV(result.windowRows).write(to: folder.appendingPathComponent("windows.csv"), atomically: true, encoding: .utf8)
        try keysCSV(result.keyEvents).write(to: folder.appendingPathComponent("keys.csv"), atomically: true, encoding: .utf8)
        try framesCSV(result.rows).write(to: folder.appendingPathComponent("frames.csv"), atomically: true, encoding: .utf8)
        try (result.summaryLines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("summary.txt"), atomically: true, encoding: .utf8)
        if let baseline = result.baseline, let image = ImageConversion.cgImage(from: baseline) {
            try ImageConversion.writePNG(image, to: folder.appendingPathComponent("baseline.png"))
        }
        for (index, pixels) in result.images.sorted(by: { $0.key < $1.key }) {
            guard let image = ImageConversion.cgImage(from: pixels) else { continue }
            try ImageConversion.writePNG(image, to: frames.appendingPathComponent(String(format: "%04d.png", index)))
        }
    }
}
