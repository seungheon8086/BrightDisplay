import AppKit
import BoostEngines

/// overlay-lab 실행 중 상태와 안전 장치 (#22)
///
/// 안전 장치 세 겹(모두 reset 후 종료): 마지막 명령 뒤 120초 자동 종료, 긴급 키 ⌃⌥⌘B, SIGINT·SIGTERM.
/// 표준 입력 EOF도 reset 후 종료한다. 범위 검사는 엔진이 한다.
@MainActor
final class Lab {
    /// `k`, `edr` 명령의 배율 기준(슬라이더 nit)
    static let sliderNits: Double = 500
    /// 자동 종료 시간. 고정값이고 바꿀 수 없다.
    static let autoExitSeconds: TimeInterval = 120
    static let sampleSeconds: TimeInterval = 1

    private let engine: OverlayEngine
    private let log: EventLogFile
    private var configuration: OverlayConfiguration { engine.configuration }
    private let hotKey = EmergencyHotKey()
    private var signalSources: [any DispatchSourceSignal] = []
    private var screenObserver: (any NSObjectProtocol)?
    private var autoExitTimer: Timer?
    private var sampleTimer: Timer?
    /// 켜져 있으면 목표 nit와 내용. 엔진에 성공한 호출로만 바뀐다.
    private var current: (targetNits: Double, content: OverlayConfiguration.Content)?
    /// 지난 sample 때의 엔진 카운터. 1초 동안 그린·건너뛴 횟수를 구하는 기준이다.
    private var lastSampleCounts = (drawn: 0, skipped: 0)

    init(engine: OverlayEngine, log: EventLogFile) {
        self.engine = engine
        self.log = log
    }

    /// 시작 인자를 받은 뒤의 전체 흐름. 돌아오지 않는다.
    static func run(_ options: LabOptions) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let folder = options.outputFolder.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? defaultOutputFolder(now: Date())
        let log: EventLogFile
        do {
            log = try EventLogFile(folder: folder)
        } catch {
            Console.error("overlay-lab: \(error)")
            exit(LabExitCode.failure)
        }

        let lab = Lab(engine: OverlayEngine(configuration: options.configuration), log: log)
        lab.installSafety()
        Task { await lab.start() }
        app.run()
        exit(LabExitCode.normal)  // run()은 돌아오지 않지만 타입을 맞추려고 둔다.
    }

    static func defaultOutputFolder(now: Date) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("bright-data/overlay-lab/\(formatter.string(from: now))", isDirectory: true)
    }

    // MARK: - 시작

    /// 오버레이를 띄우기 전에 신호와 긴급 키를 준비한다. 긴급 키 등록이 실패하면 종료한다.
    private func installSafety() {
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)  // 기본 동작(즉시 종료) 대신 아래 디스패치 소스가 받는다.
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [self] in
                MainActor.assumeIsolated { signalReceived(number) }
            }
            source.resume()
            signalSources.append(source)
        }

        let status = hotKey.register { [self] in
            stop(.hotkey, detail: "⌃⌥⌘B", code: LabExitCode.hotkey)
        }
        if status != noErr {
            stop(.error, detail: "⌃⌥⌘B 등록 실패(OSStatus \(status))", code: LabExitCode.failure)
        }
    }

    private func start() async {
        let availability = await engine.probe()
        if case .unavailable(let reason) = availability {
            stop(.error, detail: "probe: 사용 불가(\(reason))", code: LabExitCode.failure)
        }

        let pid = ProcessInfo.processInfo.processIdentifier
        record(.start, detail: "pid=\(pid) probe=available redraw=\(configuration.redraw.rawValue) out=\(log.url.path)")
        Console.line("""
            overlay-lab 시작 (pid \(pid))
            기록: \(log.url.path)
            설정: \(Self.describe(configuration))
            명령: k <배율> | edr <h> | nits <값> | off | status | note <글> | quit | 빈 줄 = 연장
            안전: 마지막 명령 뒤 \(Int(Self.autoExitSeconds))초에 자동 종료, ⌃⌥⌘B, Ctrl+C
            """)

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [self] _ in
            MainActor.assumeIsolated { recordState(.screenParams) }
        }
        restartAutoExitTimer()
        startReadingStandardInput()
    }

    private func startReadingStandardInput() {
        let thread = Thread { [self] in
            while let line = readLine(strippingNewline: true) {
                DispatchQueue.main.async { MainActor.assumeIsolated { self.handle(line: line) } }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.stop(.quit, detail: "표준 입력 닫힘(EOF)", code: LabExitCode.normal) }
            }
        }
        thread.start()
    }

    // MARK: - 명령

    func handle(line: String) {
        let command: LabCommand
        switch LabCommand.parse(line) {
        case .failure(let error):
            // 해석할 수 없는 줄은 무시한다. 오버레이 상태와 타이머는 그대로다.
            Console.error("명령 오류: \(error)")
            record(.error, detail: "명령 해석 실패: \(error) [입력: \(line)]")
            return
        case .success(let parsed):
            command = parsed
        }

        restartAutoExitTimer()
        switch command {
        case .factor(let factor):
            apply(targetNits: Self.sliderNits * factor, content: .factor, event: .apply, input: line)
        case .headroomOnly(let headroom):
            apply(targetNits: Self.sliderNits * headroom, content: .headroomOnly, event: .edr, input: line)
        case .nits(let nits):
            apply(targetNits: nits, content: configuration.content, event: .apply, input: line)
        case .off:
            engine.reset()
            setCurrent(nil)
            record(.reset, detail: "off")
            Console.line("꺼짐")
        case .status:
            Console.line(statusText())
            recordState(.status)
        case .quit:
            stop(.quit, detail: "quit 명령", code: LabExitCode.normal)
        case .extend:
            record(.extend)
        case .note(let text):
            record(.note, detail: text)
            Console.line("기록: \(text)")
        }
    }

    private func apply(targetNits: Double, content: OverlayConfiguration.Content, event: LabEvent, input: String) {
        let factor = targetNits / Self.sliderNits
        do throws(BoostEngineError) {
            try engine.apply(targetNits: targetNits, content: content)
        } catch {
            setCurrent(nil)  // 엔진은 어떤 오류 뒤에도 꺼져 있다.
            let message = "\(Self.describe(error)); 오버레이 꺼짐 [입력: \(input)]"
            record(.error, targetNits: targetNits, factor: factor, content: content, detail: message)
            Console.error("거부: \(message)")
            return
        }

        if factor > 1.0 {
            setCurrent((targetNits, content))
            record(event, targetNits: targetNits, factor: factor, content: content, overlayOn: true)
            Console.line("켜짐: \(targetNits)nit, k \(factor), \(content.rawValue)")
        } else {
            setCurrent(nil)
            record(event, targetNits: targetNits, factor: factor, content: content, detail: "k = 1.0, 오버레이 꺼짐")
            Console.line("꺼짐(k = 1.0)")
        }
    }

    // MARK: - 종료

    private func signalReceived(_ number: Int32) {
        let name = number == SIGINT ? "SIGINT" : number == SIGTERM ? "SIGTERM" : "신호 \(number)"
        stop(.signal, detail: name, code: LabExitCode.signal(number))
    }

    /// 먼저 reset하고, 기록한 뒤 종료한다.
    private func stop(_ event: LabEvent, detail: String, code: Int32) -> Never {
        engine.reset()
        setCurrent(nil)
        let message = "\(detail) → reset 후 종료(코드 \(code))"
        record(event, detail: message)
        if code == LabExitCode.normal {
            Console.line(message)
        } else {
            Console.error("overlay-lab: \(message)")
        }
        exit(code)
    }

    // MARK: - 타이머

    private func restartAutoExitTimer() {
        autoExitTimer?.invalidate()
        autoExitTimer = Timer.scheduledTimer(withTimeInterval: Self.autoExitSeconds, repeats: false) { [self] _ in
            MainActor.assumeIsolated {
                stop(.timeout, detail: "마지막 명령 뒤 \(Int(Self.autoExitSeconds))초", code: LabExitCode.timeout)
            }
        }
    }

    /// 켜짐 상태를 바꾸고, 켜진 동안만 1초마다 sample을 기록한다.
    private func setCurrent(_ value: (targetNits: Double, content: OverlayConfiguration.Content)?) {
        current = value
        if value == nil { lastSampleCounts = (0, 0) }  // 엔진 reset이 카운터를 0으로 돌린다.
        if value == nil {
            sampleTimer?.invalidate()
            sampleTimer = nil
        } else if sampleTimer == nil {
            sampleTimer = Timer.scheduledTimer(withTimeInterval: Self.sampleSeconds, repeats: true) { [self] _ in
                MainActor.assumeIsolated { recordSample() }
            }
        }
    }

    // MARK: - 기록

    /// 현재 상태(켜져 있으면 목표 nit·배율·내용)와 NSScreen 값을 기록한다.
    private func recordState(_ event: LabEvent, detail: String = "") {
        guard let current else {
            record(event, detail: "꺼짐")
            return
        }
        record(event, targetNits: current.targetNits, factor: current.targetNits / Self.sliderNits,
               content: current.content, detail: detail, overlayOn: true)
    }

    /// 1초마다. 지난 1초 동안 그린 횟수와 건너뛴 횟수를 detail 맨 앞에 쓴다(`draws=N skipped=M`).
    private func recordSample() {
        let counts = (drawn: engine.framesDrawn, skipped: engine.framesSkipped)
        let detail = "draws=\(counts.drawn - lastSampleCounts.drawn) skipped=\(counts.skipped - lastSampleCounts.skipped)"
        lastSampleCounts = counts
        recordState(.sample, detail: detail)
    }

    /// 한 줄을 바로 쓴다. NSScreen 값은 쓰는 순간에 읽는다. 쓰기가 실패하면 reset 후 종료한다(기록 없는 측정을 막는다).
    /// - Parameter overlayOn: factor가 지금 켜져 있는 배율이면 true. 그때만 4.4 메모를 붙인다.
    private func record(
        _ event: LabEvent,
        targetNits: Double? = nil,
        factor: Double? = nil,
        content: OverlayConfiguration.Content? = nil,
        detail: String = "",
        overlayOn: Bool = false
    ) {
        let screen = BuiltInScreen.edrValues()
        var detail = detail
        if overlayOn, let factor {
            let note = Self.headroomNote(factor: factor, screen: screen)
            if !note.isEmpty { detail = detail.isEmpty ? note : "\(detail); \(note)" }
        }
        let row = EventRow(
            time: Date(), event: event, targetNits: targetNits, factor: factor,
            configuration: configuration, content: content, screen: screen, detail: detail
        )
        do {
            try log.write(row)
        } catch {
            engine.reset()
            Console.error("overlay-lab: 기록 실패(\(error.localizedDescription)) → reset 후 종료(코드 \(LabExitCode.failure))")
            exit(LabExitCode.failure)
        }
    }

    // MARK: - 글

    /// 4.4: k가 그 순간 NSScreen current보다 크면 0-5에서는 기록만 한다.
    static func headroomNote(factor: Double, screen: ScreenEDR?) -> String {
        guard let screen, factor > screen.current else { return "" }
        return "k > NSScreen EDR current"
    }

    static func describe(_ configuration: OverlayConfiguration) -> String {
        "path \(configuration.path.rawValue), headroom \(configuration.headroom.rawValue), "
            + "compositing \(configuration.compositing.rawValue), area \(configuration.area.rawValue), "
            + "filter-on \(configuration.filterOn.rawValue), reveal \(configuration.reveal.rawValue), "
            + "inset \(configuration.insetArgument), redraw \(configuration.redraw.rawValue)"
    }

    static func describe(_ error: BoostEngineError) -> String {
        switch error {
        case .targetOutOfRange(let nits): "범위 밖 목표 \(nits)nit(500–1000만 받음)"
        case .unavailable(let reason): "사용 불가: \(reason)"
        case .systemFailure(let reason): "시스템 실패: \(reason)"
        }
    }

    private func statusText() -> String {
        let state = current.map { "켜짐(\($0.targetNits)nit, k \($0.targetNits / Self.sliderNits), \($0.content.rawValue))" } ?? "꺼짐"
        let screen = BuiltInScreen.edrValues().map {
            "current \($0.current), potential \($0.potential), reference \($0.reference)"
        } ?? "내장 화면 없음"
        return "상태: \(state)\n설정: \(Self.describe(configuration))\nNSScreen EDR: \(screen)"
    }
}

/// 표준 출력·오류에 한 줄씩 바로 쓴다.
enum Console {
    static func line(_ text: String) {
        try? FileHandle.standardOutput.write(contentsOf: Data((text + "\n").utf8))
    }

    static func error(_ text: String) {
        try? FileHandle.standardError.write(contentsOf: Data((text + "\n").utf8))
    }
}
