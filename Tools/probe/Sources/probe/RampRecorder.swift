import CoreGraphics
import Foundation
import IOKit
import Synchronization

// `probe ramp`와 `probe ramp-suite`가 같이 쓰는 기록 부분: 읽기 시작·멈춤, 파일 쓰기, 요약. (#88)

/// Ctrl-C(SIGINT)·SIGTERM을 받으면 true. 신호 처리기 안에서도 안전하게 쓸 수 있는 원자 값이다.
let rampStopRequested = Atomic<Bool>(false)

/// SIGINT·SIGTERM을 받으면 `rampStopRequested`를 켠다.
func installRampStopSignals() {
    for signalNumber in [SIGINT, SIGTERM] {
        signal(signalNumber) { _ in rampStopRequested.store(true, ordering: .relaxed) }
    }
}

/// 읽을 대상: 내장 디스플레이, `disp0`의 `AppleCLCD2` 항목, 슬라이더를 읽는 함수.
/// 4ms 간격에서 읽을 때마다 찾으면 비싸므로 한 번만 찾는다.
struct RampTarget {
    let display: CGDirectDisplayID
    let entry: RegistryEntry
    let sliderFunction: Result<DisplayServicesSource.GetBrightness, ProbeFailure>

    /// 못 찾으면 이유를 표준 오류에 쓰고 nil. `command`는 메시지 머리(`ramp`, `ramp-suite`).
    @MainActor
    static func find(command: String) -> RampTarget? {
        guard let display = builtInDisplayID() else {
            Output.errorLine("probe: \(command): 내장 디스플레이를 찾을 수 없음")
            return nil
        }
        guard let entry = RegistryEntry.service(matching: IOServiceNameMatching("disp0"))?.child(conformingTo: "AppleCLCD2") else {
            Output.errorLine("probe: \(command): disp0의 AppleCLCD2 항목을 찾을 수 없음")
            return nil
        }
        return RampTarget(display: display, entry: entry, sliderFunction: DisplayServicesSource.load())
    }
}

/// 기록 파일을 쓰는 도우미.
enum RampFiles {
    /// `~/bright-data/probe-ramp/` 폴더.
    static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("bright-data/probe-ramp", isDirectory: true)
    }

    static func timestamp(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    /// `~/bright-data/probe-ramp/<yyyyMMdd-HHmmss><suffix>/`를 만든다. 못 만들면 nil.
    static func makeFolder(command: String, suffix: String = "") -> URL? {
        let folder = root.appendingPathComponent(timestamp() + suffix, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            Output.errorLine("probe: \(command): 기록 폴더를 만들 수 없음 (\(error.localizedDescription))")
            return nil
        }
    }

    static func write(lines: [String], to url: URL, command: String) {
        do {
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
        } catch {
            Output.errorLine("probe: \(command): \(url.lastPathComponent)를 쓸 수 없음 (\(error.localizedDescription))")
        }
    }

    static func append(line: String, to url: URL) {
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((line + "\n").utf8))
    }
}

/// 기록 하나: 키 탭, 통합 로그, 레벨·슬라이더 읽기를 시작하고, `finish()`에서 멈추고 파일과 요약을 쓴다.
/// 읽기만 한다. 키를 삼키거나 바꾸지 않는다.
@MainActor
final class RampRecorder {
    struct Result {
        let summaryLines: [String]
        let keyRecords: [RampKeyRecord]
        let keyTapPlacement: String?
        /// 슬라이더가 바뀐 줄(첫 값 포함). `slider.csv`와 같다.
        let sliderRows: [RampSliderRow]
    }

    let folder: URL
    let clock: RampClock
    private let command: String
    private let seconds: Int
    private let target: RampTarget
    private let tap = RampKeyTap()
    private let log = RampLogStream()
    private let logStart: Swift.Result<Void, ProbeFailure>
    private let placement: RampKeyTap.Placement?
    private let levelReader: RampLevelReader
    private let sliderReader: RampSliderReader

    /// 읽기를 시작한다. 키 시각·로그를 못 켜도 기록은 계속하고, 그 사실을 표준 오류와 `run.txt`에 남긴다.
    /// `seconds`는 `run.txt`에 적고 읽기 버퍼를 잡는 데 쓴다(멈추는 시점은 호출한 쪽이 정한다).
    init(target: RampTarget, folder: URL, seconds: Int, command: String, stopRequested: @escaping @Sendable () -> Bool) {
        self.target = target
        self.folder = folder
        self.seconds = seconds
        self.command = command

        // 시작 때의 값은 읽기 스레드를 켜기 전에 한 번 읽는다.
        let startLevel = readRampLevel(from: target.entry)
        let startSlider = readRampSlider(function: target.sliderFunction, display: target.display)
        placement = tap.start()
        if placement == nil {
            Output.errorLine("probe: \(command): 키 시각 없음(입력 모니터링 권한). 레벨 기록은 계속한다")
        }
        logStart = log.start(
            stdoutURL: folder.appendingPathComponent("log.ndjson"), stderrURL: folder.appendingPathComponent("log-stderr.txt"),
            stopRequested: stopRequested
        )
        if case .failure(let failure) = logStart {
            Output.errorLine("probe: \(command): 통합 로그 없음 — \(failure.reason). 기록은 계속한다")
        }

        clock = RampClock.begin()
        levelReader = RampLevelReader(entry: target.entry, expectedTicks: seconds * 260)
        sliderReader = RampSliderReader(function: target.sliderFunction, display: target.display)
        writeRunInfo(level: startLevel, slider: startSlider)
        levelReader.start()
        sliderReader.start()
    }

    /// 모두 멈추고 저장한다. `headline`이 있으면 `summary.txt` 맨 위에 한 줄 더한다.
    func finish(headline: String? = nil) -> Result {
        let recording = levelReader.stop()
        let sliderRows = sliderReader.stop()
        let keyRecords = tap.stop()
        let earlyExit = log.stop()
        let elapsedSeconds = clock.milliseconds(MachClock.nowNanoseconds()) / 1000

        func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
        RampFiles.write(lines: [RampCSV.levelsHeader] + recording.rows.map { RampCSV.levelLine($0, clock: clock) }, to: file("levels.csv"), command: command)
        RampFiles.write(lines: [RampCSV.sliderHeader] + sliderRows.map { RampCSV.sliderLine($0, clock: clock) }, to: file("slider.csv"), command: command)
        if placement != nil {
            RampFiles.write(lines: [RampCSV.keysHeader] + keyRecords.map { RampCSV.keyLine($0, clock: clock) }, to: file("keys.csv"), command: command)
        }

        var logNote: String?
        var logLineCount: Int?
        if case .failure(let failure) = logStart {
            logNote = "통합 로그 시작 실패: \(failure.reason)"
        } else {
            let data = (try? Data(contentsOf: file("log.ndjson"))) ?? Data()
            logLineCount = countNDJSONLines(in: data)
            if let earlyExit {
                let stderrText = (try? String(contentsOf: file("log-stderr.txt"), encoding: .utf8)) ?? ""
                let firstLine = stderrText.split(separator: "\n").first.map { " — \($0)" } ?? ""
                logNote = "log stream이 기록 중간(t=\(RampSummary.ms(clock.milliseconds(earlyExit.ns))) ms)에 끝남 (종료 코드 \(earlyExit.status))\(firstLine). 그 뒤 로그 없음. log-stderr.txt 확인"
            }
        }
        if let logNote { RampFiles.append(line: "끝날 때 알림: \(logNote)", to: file("run.txt")) }

        let clock = clock
        let analysis = RampAnalysis.analyze(
            levels: RampAnalysis.levelPoints(from: recording.rows, clock: clock),
            keys: keyRecords.compactMap { record in
                guard case .key(let event) = record.kind else { return nil }
                return RampKeyPoint(tMs: clock.milliseconds(record.ns), key: event.key, state: event.state, isRepeat: event.isRepeat)
            },
            sliders: sliderRows.compactMap { row in
                row.reading.value.map { RampSliderPoint(tMs: clock.milliseconds(row.ns), value: $0) }
            }
        )
        var summary = RampSummary(
            analysis: analysis,
            sampling: RampSamplingStats(
                tickCount: recording.tickCount, intervalsNs: recording.intervalsNs, readDurationsNs: recording.readDurationsNs
            ),
            keyCounts: RampKeyCounts(keyRecords),
            keyTapPlacement: placement?.rawValue, logLineCount: logLineCount, logNote: logNote,
            folderPath: folder.path, seconds: elapsedSeconds
        ).lines()
        if let headline { summary.insert(headline, at: 0) }
        RampFiles.write(lines: summary, to: file("summary.txt"), command: command)
        return Result(summaryLines: summary, keyRecords: keyRecords, keyTapPlacement: placement?.rawValue, sliderRows: sliderRows)
    }

    private func writeRunInfo(level: RampLevelReading, slider: RampSliderReading) {
        func nit(_ value: Double?) -> String { value.map { String(format: "%.2f nit", $0) } ?? "읽지 못함" }
        let logText: String
        switch logStart {
        case .success: logText = "시작함"
        case .failure(let failure): logText = "시작 실패 (\(failure.reason))"
        }
        let lines = [
            "# probe ramp 시작 정보",
            "시작 시각: \(clock.wallText(clock.startNs))",
            "macOS: \(SystemInfo.osVersion)",
            "기종: \(SystemInfo.model ?? "모름")",
            "명령 인자: \(CommandLine.arguments.dropFirst().joined(separator: " "))",
            "기록 시간: \(seconds)초",
            "읽기 간격 목표: 레벨·cap 4ms(전용 스레드), 슬라이더 20ms(메인 스레드). 실제 간격은 summary.txt",
            "키 탭 위치: \(placement?.rawValue ?? "없음(입력 모니터링 권한)")",
            "통합 로그: \(logText)",
            "시작 시 레벨: \(level.levelRaw.map { String($0) } ?? "-") (\(nit(level.levelNits)))",
            "시작 시 cap: \(level.capRaw.map { String($0) } ?? "-") (\(nit(level.capNits)))",
            "시작 시 슬라이더: \(slider.value.map { String($0) } ?? "읽지 못함")",
        ]
        RampFiles.write(lines: lines, to: folder.appendingPathComponent("run.txt"), command: command)
    }
}
