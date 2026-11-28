import CoreGraphics
import Foundation
import IOKit
import Synchronization

/// Ctrl-C(SIGINT)·SIGTERM을 받으면 true. 신호 처리기 안에서도 안전하게 쓸 수 있는 원자 값이다.
private let rampStopRequested = Atomic<Bool>(false)

/// `probe ramp [초]`: 밝기가 바뀔 때 백라이트 지시(`IOMFBBrightnessLevel`)가 언제, 몇 번에, 어떤 모양으로 바뀌는지 시간순으로 남긴다. (#88)
///
/// 읽기만 한다. 레지스트리·슬라이더에 쓰지 않고, 키를 삼키거나 바꾸지 않는다.
/// 기록은 저장소 밖 `~/bright-data/probe-ramp/<yyyyMMdd-HHmmss>/`에만 쓴다:
/// `run.txt`, `levels.csv`, `slider.csv`, `keys.csv`, `log.ndjson`, `log-stderr.txt`, `summary.txt`.
/// 읽는 법과 한계는 `docs/research/brightness-ramp.md`.
@MainActor
enum Ramp {
    static func run(seconds: Int) -> Int32 {
        // 1. 내장 디스플레이와 AppleCLCD2 항목을 한 번만 찾는다. 4ms 간격에서 읽을 때마다 찾으면 비싸다.
        guard let display = builtInDisplayID() else {
            Output.errorLine("probe: ramp: 내장 디스플레이를 찾을 수 없음")
            return 1
        }
        guard let entry = RegistryEntry.service(matching: IOServiceNameMatching("disp0"))?.child(conformingTo: "AppleCLCD2") else {
            Output.errorLine("probe: ramp: disp0의 AppleCLCD2 항목을 찾을 수 없음")
            return 1
        }
        let sliderFunction = DisplayServicesSource.load()
        guard let folder = makeFolder() else { return 1 }

        for signalNumber in [SIGINT, SIGTERM] {
            signal(signalNumber) { _ in rampStopRequested.store(true, ordering: .relaxed) }
        }

        // 2–3. 키 탭, 로그를 시작하고 run.txt를 쓴다. 시작 때의 값은 읽기 스레드를 켜기 전에 한 번 읽는다.
        let startLevel = readRampLevel(from: entry)
        let startSlider = readRampSlider(function: sliderFunction, display: display)
        let tap = RampKeyTap()
        let placement = tap.start()
        if placement == nil {
            Output.errorLine("probe: ramp: 키 시각 없음(입력 모니터링 권한). 레벨 기록은 계속한다")
        }
        let log = RampLogStream()
        let logStart = log.start(
            stdoutURL: folder.appendingPathComponent("log.ndjson"), stderrURL: folder.appendingPathComponent("log-stderr.txt"),
            stopRequested: { rampStopRequested.load(ordering: .relaxed) }
        )
        if case .failure(let failure) = logStart {
            Output.errorLine("probe: ramp: 통합 로그 없음 — \(failure.reason). 기록은 계속한다")
        }

        let clock = RampClock.begin()
        writeRunInfo(
            to: folder, seconds: seconds, clock: clock, placement: placement, logStart: logStart,
            level: startLevel, slider: startSlider
        )

        let levelReader = RampLevelReader(entry: entry, expectedTicks: seconds * 260)
        let sliderReader = RampSliderReader(function: sliderFunction, display: display)
        levelReader.start()
        sliderReader.start()
        Output.line("지금부터 \(seconds)초 기록. 밝기 키를 누르세요. Ctrl-C로 일찍 끝냄")

        // 메인 런 루프를 돌려 슬라이더 타이머(메인 큐)를 처리한다. 키 탭은 자기 스레드에서 돈다.
        // 타이머를 하나 걸어 두어, 처리할 입력원이 없어도 run(mode:before:)이 바로 돌아오지 않게 한다.
        let keepAlive = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in }
        let endNs = clock.startNs + UInt64(seconds) * 1_000_000_000
        while !rampStopRequested.load(ordering: .relaxed), MachClock.nowNanoseconds() < endNs {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
        keepAlive.invalidate()

        // 4. 모두 멈추고 저장한다. 신호로 끝나도 같은 순서다.
        let recording = levelReader.stop()
        let sliderRows = sliderReader.stop()
        let keyRecords = tap.stop()
        let earlyExit = log.stop()
        let elapsedSeconds = clock.milliseconds(MachClock.nowNanoseconds()) / 1000

        write(lines: [RampCSV.levelsHeader] + recording.rows.map { RampCSV.levelLine($0, clock: clock) }, to: folder.appendingPathComponent("levels.csv"))
        write(lines: [RampCSV.sliderHeader] + sliderRows.map { RampCSV.sliderLine($0, clock: clock) }, to: folder.appendingPathComponent("slider.csv"))
        if placement != nil {
            write(lines: [RampCSV.keysHeader] + keyRecords.map { RampCSV.keyLine($0, clock: clock) }, to: folder.appendingPathComponent("keys.csv"))
        }

        var logNote: String?
        var logLineCount: Int?
        if case .failure(let failure) = logStart {
            logNote = "통합 로그 시작 실패: \(failure.reason)"
        } else {
            let data = (try? Data(contentsOf: folder.appendingPathComponent("log.ndjson"))) ?? Data()
            logLineCount = countNDJSONLines(in: data)
            if let earlyExit {
                let stderrText = (try? String(contentsOf: folder.appendingPathComponent("log-stderr.txt"), encoding: .utf8)) ?? ""
                let firstLine = stderrText.split(separator: "\n").first.map { " — \($0)" } ?? ""
                logNote = "log stream이 기록 중간(t=\(RampSummary.ms(clock.milliseconds(earlyExit.ns))) ms)에 끝남 (종료 코드 \(earlyExit.status))\(firstLine). 그 뒤 로그 없음. log-stderr.txt 확인"
            }
        }
        if let logNote { appendRunInfo("끝날 때 알림: \(logNote)", to: folder) }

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
        let summary = RampSummary(
            analysis: analysis,
            sampling: RampSamplingStats(
                tickCount: recording.tickCount, intervalsNs: recording.intervalsNs, readDurationsNs: recording.readDurationsNs
            ),
            keyCounts: RampKeyCounts(keyRecords),
            keyTapPlacement: placement?.rawValue, logLineCount: logLineCount, logNote: logNote,
            folderPath: folder.path, seconds: elapsedSeconds
        ).lines()
        write(lines: summary, to: folder.appendingPathComponent("summary.txt"))
        Output.line("")
        for line in summary { Output.line(line) }
        return 0
    }

    // MARK: 기록 파일

    /// `~/bright-data/probe-ramp/<yyyyMMdd-HHmmss>/`를 만든다. 못 만들면 nil.
    private static func makeFolder() -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("bright-data/probe-ramp/\(formatter.string(from: Date()))", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            Output.errorLine("probe: ramp: 기록 폴더를 만들 수 없음 (\(error.localizedDescription))")
            return nil
        }
    }

    private static func write(lines: [String], to url: URL) {
        do {
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
        } catch {
            Output.errorLine("probe: ramp: \(url.lastPathComponent)를 쓸 수 없음 (\(error.localizedDescription))")
        }
    }

    private static func writeRunInfo(
        to folder: URL, seconds: Int, clock: RampClock, placement: RampKeyTap.Placement?,
        logStart: Result<Void, ProbeFailure>, level: RampLevelReading, slider: RampSliderReading
    ) {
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
        write(lines: lines, to: folder.appendingPathComponent("run.txt"))
    }

    private static func appendRunInfo(_ line: String, to folder: URL) {
        guard let handle = try? FileHandle(forWritingTo: folder.appendingPathComponent("run.txt")) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((line + "\n").utf8))
    }
}
