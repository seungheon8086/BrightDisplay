import ApplicationServices
import Foundation

/// `probe ramp-suite [--app <앱 경로>]`: 밝기 키를 자동으로 눌러 계획의 여섯 기록을 한 번에 한다. (#88)
///
/// 밝기는 **밝기 키 사건을 합성해서만** 바꾼다(공개 API, 손쉬운 사용 권한). 슬라이더·레지스트리에 쓰지 않는다.
/// 앱 끄기·켜기는 `NSRunningApplication`·`NSWorkspace`만 쓴다. 묶음이 도는 동안 화면이 꺼지지 않게 한다.
/// 기록은 `~/bright-data/probe-ramp/` 아래에만 쓴다: 기록마다 폴더(`ramp`와 같은 파일 + `script.csv`),
/// 묶음 보고 `suite-<시각>.txt`, 자리 맞추기에 누른 키 `suite-<시각>-normalize.csv`.
/// Ctrl-C면 누르고 있던 키의 뗌을 보내고, 지금 기록을 저장한 뒤 멈춘다. 앱 상태·밝기는 되돌리지 않는다.
@MainActor
enum RampSuite {
    static let command = "ramp-suite"

    static func run(_ arguments: RampSuiteArguments) -> Int32 {
        // 시작 전 확인: 하나라도 안 되면 아무것도 누르기 전에 끝낸다.
        guard AXIsProcessTrusted() else {
            Output.errorLine("probe: \(command): 키를 보내려면 손쉬운 사용 권한이 필요함. 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 터미널을 켜 주세요")
            return 1
        }
        guard let target = RampTarget.find(command: command) else { return 1 }
        do {
            try FileManager.default.createDirectory(at: RampFiles.root, withIntermediateDirectories: true)
        } catch {
            Output.errorLine("probe: \(command): 기록 폴더를 만들 수 없음 (\(error.localizedDescription))")
            return 1
        }
        let wake: RampWakeLock
        switch RampWakeLock.acquire(reason: "probe ramp-suite: 밝기 키 측정 중") {
        case .success(let lock): wake = lock
        case .failure(let failure):
            Output.errorLine("probe: \(command): \(failure.reason)")
            return 1
        }
        defer { wake.release() }

        installRampStopSignals()
        // 처리할 입력원이 없어도 run(mode:before:)이 바로 돌아오지 않게 타이머를 하나 걸어 둔다.
        let keepAlive = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in }
        defer { keepAlive.invalidate() }

        let session = RampSuiteSession(target: target, app: RampAppControl.resolve(appPath: arguments.appPath))
        session.run()
        return 0
    }
}

@MainActor
private final class RampSuiteSession {
    private let target: RampTarget
    private let app: RampAppControl
    private let startedAt = MachClock.nowNanoseconds()
    private let clock = RampClock.begin()
    private let stamp = RampFiles.timestamp()
    private var report = RampSuiteReport()
    /// 자리 맞추기(기록 밖)에서 누른 키.
    private var normalizeSent: [RampSentEvent] = []

    init(target: RampTarget, app: RampAppControl) {
        self.target = target
        self.app = app
    }

    private var suiteURL: URL { RampFiles.root.appendingPathComponent("suite-\(stamp).txt") }
    private var normalizeURL: URL { RampFiles.root.appendingPathComponent("suite-\(stamp)-normalize.csv") }

    func run() {
        let startedWithApp = app.isRunning
        let startSlider = readSlider()
        report.startLines = [
            "시작 시각: \(clock.wallText(clock.startNs))",
            "macOS: \(SystemInfo.osVersion)",
            "기종: \(SystemInfo.model ?? "모름")",
            "앱: \(startedWithApp ? "켜져 있었음" : "꺼져 있었음") (\(app.bundleID), \(app.url?.path ?? "경로 못 찾음"))",
            "슬라이더: \(startSlider.map { String($0) } ?? "읽지 못함")",
        ]
        flush()
        Output.line("ramp-suite 시작: 앱 \(startedWithApp ? "켜짐" : "꺼짐"), 슬라이더 \(startSlider.map { String($0) } ?? "?"). 약 4분. Ctrl-C로 멈춤")

        var blocked: String?
        let recordings = RampSuitePlan.recordings
        for recording in recordings {
            var entry = RampSuiteReport.Entry(number: recording.number, name: recording.name)
            if RampWait.stopRequested {
                entry.skipReason = "Ctrl-C로 멈춤"
            } else if let blocked {
                entry.skipReason = blocked
            } else if recording.appRunning, app.url == nil {
                entry.skipReason = "앱을 찾을 수 없음 (--app으로 경로를 주세요)"
            } else if let failure = switchApp(running: recording.appRunning) {
                blocked = "앱 \(recording.appRunning ? "켜기" : "끄기") 실패: \(failure). 그 뒤 기록은 건너뜀"
                entry.skipReason = blocked
            } else if !RampWait.stopRequested {
                record(recording, into: &entry)
            } else {
                entry.skipReason = "Ctrl-C로 멈춤"
            }
            report.entries.append(entry)
            flush()
        }

        if RampWait.stopRequested {
            report.notes.append("Ctrl-C로 멈춤. 앱 상태와 밝기는 되돌리지 않았다")
        } else {
            restoreStart(startedWithApp: startedWithApp, startSlider: startSlider)
        }
        let endSlider = readSlider()
        report.endLines = [
            "앱: \(app.isRunning ? "켜짐" : "꺼짐")",
            "슬라이더: \(endSlider.map { String($0) } ?? "읽지 못함")",
        ] + report.endLines
        report.elapsedSeconds = Double(MachClock.nowNanoseconds() - startedAt) / 1e9
        flush()
        Output.line("")
        for line in report.lines() { Output.line(line) }
        Output.line("보고 파일: \(suiteURL.path)")
    }

    // MARK: 기록 하나

    private func record(_ recording: RampSuiteRecording, into entry: inout RampSuiteReport.Entry) {
        let tag = "[\(recording.number)/\(RampSuitePlan.recordings.count)] \(recording.name)"
        Output.line("\(tag): 자리 \(recording.startSlot)칸으로 맞춤 (앱 \(recording.appRunning ? "켬" : "끔"))")
        let placement = place(slot: recording.startSlot)
        entry.placement = placement
        if RampWait.stopRequested {
            entry.skipReason = "Ctrl-C로 멈춤"
            return
        }
        guard let folder = RampFiles.makeFolder(command: RampSuite.command, suffix: "-suite-\(recording.number)") else {
            entry.skipReason = "기록 폴더를 만들 수 없음"
            return
        }
        let events = recording.script
        let seconds = recording.recordSeconds
        Output.line("\(tag): \(seconds)초 기록 시작")

        let recorder = RampRecorder(
            target: target, folder: folder, seconds: seconds, command: RampSuite.command,
            stopRequested: { rampStopRequested.load(ordering: .relaxed) }
        )
        // 기록을 시작하고 1초 뒤에 스크립트를 시작한다.
        let scriptStartNs = recorder.clock.startNs + UInt64(RampSuiteRecording.scriptStartDelayMs * 1e6)
        let sender = RampKeySender(
            events: events, startNs: scriptStartNs, stopRequested: { rampStopRequested.load(ordering: .relaxed) }
        )
        sender.start()
        let endNs = recorder.clock.startNs + UInt64(seconds) * 1_000_000_000
        while !RampWait.stopRequested, MachClock.nowNanoseconds() < endNs { RampWait.step() }
        // 멈춤 요청이면 보내는 스레드가 뗌을 보내고 끝낸다. 끝날 때까지 기다린 뒤 기록을 닫는다.
        let outcome = sender.finish()

        let headline = "묶음 기록 \(recording.number): \(recording.name), 스크립트의 warmup 동작 수 \(recording.warmupCount)"
        let result = recorder.finish(headline: headline)
        RampFiles.write(
            lines: [RampScriptCSV.header] + outcome.sent.map { RampScriptCSV.line($0, clock: recorder.clock) },
            to: folder.appendingPathComponent("script.csv"), command: RampSuite.command
        )
        entry.folder = folder.path
        entry.sentCount = outcome.sent.count
        entry.failedCount = outcome.failedCount
        if result.keyTapPlacement != nil {
            entry.caughtCount = result.keyRecords.filter { if case .key = $0.kind { true } else { false } }.count
        }
        Output.line("\(tag): 끝 (보낸 키 \(outcome.sent.count)개, 잡힌 키 \(entry.caughtCount.map(String.init) ?? "-")개)")
    }

    // MARK: 자리 맞추기

    /// 밝기를 `slot`칸으로 맞추고, 3초 뒤 슬라이더를 읽어 본 결과를 글로 돌려준다. 다르면 "자리 다름"을 적고 그대로 진행한다.
    @discardableResult
    private func place(slot: Int) -> String {
        let before = readSlider()
        // 앱이 켜져 있고 슬라이더가 1.0이면 부스트 중일 수 있다. 읽지 못하면 켜져 있는 것만으로 부스트 중으로 본다.
        let boosted = app.isRunning && (before.map { $0 >= 1 - RampGrid.sliderTolerance } ?? true)
        let events = RampScript.placement(slot: slot, boosted: boosted)
        let startNs = MachClock.nowNanoseconds() + 100_000_000
        let outcome = send(events, startNs: startNs)
        normalizeSent += outcome.sent
        guard RampWait.seconds(3) else { return "자리 확인 못 함: 멈춤 요청" }

        let expected = RampGrid.expectedSlider(slot: slot)
        let target = slot > RampGrid.stepsPerRange ? "부스트 \(slot)칸(\(RampGrid.percent(slot: slot))%): 슬라이더 1.0" : "\(slot)/16"
        guard let reading = readSlider() else { return "자리 확인 못 함: 슬라이더를 읽지 못함 (목표 \(target))" }
        if RampGrid.sliderMatches(slot: slot, reading: reading) {
            return "자리 확인: 목표 \(target), 슬라이더 \(reading)"
        }
        return "자리 다름: 기대 \(expected), 읽음 \(reading) (목표 \(target))"
    }

    private func send(_ events: [RampScriptEvent], startNs: UInt64) -> RampKeySender.Outcome {
        let sender = RampKeySender(events: events, startNs: startNs, stopRequested: { rampStopRequested.load(ordering: .relaxed) })
        sender.start()
        while !sender.isFinished { RampWait.step() }
        return sender.finish()
    }

    // MARK: 앱 켜고 끄기

    /// 앱을 원하는 상태로 만든다. 이미 그 상태면 아무것도 하지 않는다. 안 되면 이유.
    /// 끄기: 5초 안에 꺼지는지 보고, 꺼진 뒤 3초 더 기다린다(앱의 되돌리기 흔들기 약 1초). 켜기: 켠 뒤 5초 기다린다.
    private func switchApp(running want: Bool) -> String? {
        guard app.isRunning != want else { return nil }
        if want {
            Output.line("앱 켜는 중")
            if let failure = app.launch(timeout: 10) { return failure }
            guard RampWait.seconds(5) else { return "멈춤 요청" }
            return app.isRunning ? nil : "켠 뒤 앱이 실행 중이 아님"
        }
        Output.line("앱 끄는 중")
        guard app.terminate(timeout: 5) else { return RampWait.stopRequested ? "멈춤 요청" : "5초 안에 꺼지지 않음" }
        guard RampWait.seconds(3) else { return "멈춤 요청" }
        return nil
    }

    // MARK: 끝내기

    /// 시작 때의 앱 상태와 슬라이더 칸(가장 가까운 k/16, 1.0이면 16/16)으로 돌려놓는다.
    private func restoreStart(startedWithApp: Bool, startSlider: Double?) {
        Output.line("시작 때 상태로 되돌리는 중")
        if let failure = switchApp(running: startedWithApp) {
            report.endLines.append("앱을 시작 때 상태로 못 돌림: \(failure)")
        }
        guard !RampWait.stopRequested else { return }
        guard let startSlider else {
            report.endLines.append("시작 때 슬라이더를 읽지 못해 밝기는 되돌리지 않음")
            return
        }
        let slot = RampGrid.nearestSlot(toSlider: startSlider)
        report.endLines.append("밝기 되돌림: \(place(slot: slot))")
    }

    // MARK: 도우미

    private func readSlider() -> Double? {
        readRampSlider(function: target.sliderFunction, display: target.display).value
    }

    /// 보고와 자리 맞추기 키 기록을 쓴다. 중간에 끝나도 그때까지의 것이 남게 기록마다 쓴다.
    private func flush() {
        report.elapsedSeconds = Double(MachClock.nowNanoseconds() - startedAt) / 1e9
        RampFiles.write(lines: report.lines(), to: suiteURL, command: RampSuite.command)
        RampFiles.write(
            lines: [RampScriptCSV.header] + normalizeSent.map { RampScriptCSV.line($0, clock: clock) },
            to: normalizeURL, command: RampSuite.command
        )
    }
}
