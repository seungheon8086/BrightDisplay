import AppKit
import BoostEngines
import Foundation
import LabSupport

/// D 엔진 쓰기 실험 도구. 화면과 밝기를 바꾸므로 사용자가 화면을 보며 직접 실행한다. (#34)
///
///     swift run direct-lab --stage 1|2|3 [--out <폴더>]
///
/// 실행 방법과 안전 수칙: docs/research/d-engine-lab.md
@main
struct DirectLab {
    @MainActor
    static func main() {
        switch DirectInvocation.parse(Array(CommandLine.arguments.dropFirst())) {
        case .failure(let error):
            Console.error("direct-lab: \(error)")
            Console.error(DirectInvocation.usage)
            exit(LabExitCode.usage)
        case .success(.help):
            Console.line(DirectInvocation.usage)
            exit(LabExitCode.normal)
        case .success(.run(let options)):
            run(options)
        }
    }

    /// 시작 조건을 확인하고 실행한다. 돌아오지 않는다.
    /// 조건 중 하나라도 안 되면 **쓰기 전에** 종료한다(코드 1). 슬라이더에 같은 값을 다시 써 보는 확인은 맨 마지막이다.
    @MainActor
    private static func run(_ options: DirectLabOptions) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        func fail(_ message: String) -> Never {
            Console.error("direct-lab: \(message) → 아무것도 쓰지 않고 종료(코드 \(LabExitCode.failure))")
            exit(LabExitCode.failure)
        }

        // 1. 내장 디스플레이, AppleCLCD2, 두 키 읽기
        guard let display = builtInDisplayID() else { fail("내장 디스플레이를 찾을 수 없다") }
        let framebuffer: RegistryFramebuffer
        let level: Double
        let cap: Double
        do {
            framebuffer = try RegistryFramebuffer()
            level = try framebuffer.read(.level)
            cap = try framebuffer.read(.cap)
        } catch {
            fail("프레임버퍼를 읽을 수 없다: \(error)")
        }

        // 2. 기록 파일
        let folder = options.outputFolder.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? EventLogFile.defaultFolder(tool: "direct-lab", now: Date())
        let file: EventLogFile
        do {
            file = try EventLogFile(folder: folder, columns: DirectEventRow.columns)
        } catch {
            fail("\(error)")
        }

        // 3. 슬라이더 심볼 세 개와 CanChange (아직 쓰지 않는다)
        let slider: DisplayServicesSlider
        do {
            slider = try DisplayServicesSlider(display: display)
        } catch {
            fail("DisplayServices를 쓸 수 없다: \(error)")
        }
        guard slider.canChange() else { fail("DisplayServicesCanChangeBrightness가 거짓이다") }
        let original: Float
        do {
            original = try slider.get()
        } catch {
            fail("슬라이더를 읽을 수 없다: \(error)")
        }

        // 4. DisplayBrightnessCap(다른 큐에서 읽고, 결과는 메인에서 받는다). 받은 뒤 나머지 시작 절차를 잇는다.
        Console.line("DisplayBrightnessCap을 읽는 중…")
        CoreBrightnessCapReader().read { result in
            let displayBrightnessCap: Double
            switch result {
            case .success(let value): displayBrightnessCap = value
            case .failure(let error): fail("DisplayBrightnessCap을 읽을 수 없다: \(error)")
            }
            let baseline = DirectBaseline(level: level, cap: cap, slider: original, displayBrightnessCap: displayBrightnessCap)
            finishStartup(options, baseline: baseline, framebuffer: framebuffer, slider: slider, file: file)
        }
        app.run()
        exit(LabExitCode.normal)  // run()은 돌아오지 않지만 타입을 맞추려고 둔다.
    }

    /// 긴급 키와 신호를 준비하고, 슬라이더에 같은 값을 다시 써 확인한 뒤 명령을 받기 시작한다.
    @MainActor
    private static func finishStartup(
        _ options: DirectLabOptions, baseline: DirectBaseline,
        framebuffer: RegistryFramebuffer, slider: DisplayServicesSlider, file: EventLogFile
    ) {
        func fail(_ message: String) -> Never {
            Console.error("direct-lab: \(message) → 아무것도 쓰지 않고 종료(코드 \(LabExitCode.failure))")
            exit(LabExitCode.failure)
        }

        let clock = ContinuousClock()
        let origin = clock.now
        let session = DirectSession(
            stage: options.stage, baseline: baseline, framebuffer: framebuffer, slider: slider,
            capReader: CoreBrightnessCapReader(), sink: FileSink(file: file),
            now: {
                let elapsed = origin.duration(to: clock.now).components
                return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            },
            say: { Console.line($0) }, sayError: { Console.error($0) }, onExit: { exit($0) }
        )

        // 긴급 키와 신호
        let hotKey = EmergencyHotKey()
        let status = hotKey.register { session.terminate(.hotkey) }
        if status != noErr { fail("⌃⌥⌘B 등록 실패(OSStatus \(status))") }
        var signalSources: [any DispatchSourceSignal] = []
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)  // 기본 동작(즉시 종료) 대신 아래 디스패치 소스가 받는다.
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { session.terminate(.signal(number)) } }
            source.resume()
            signalSources.append(source)
        }

        // 슬라이더에 같은 값을 다시 쓰고 Get으로 확인한다. 선언이 가설이므로, 이 확인이 통과한 뒤에만 쓰기를 시작한다.
        do {
            try slider.set(baseline.slider)
            let readBack = try slider.get()
            guard readBack == baseline.slider else {
                fail("같은 값 다시 쓰기 확인 실패: 쓴 값 \(baseline.slider), 읽은 값 \(readBack)")
            }
        } catch {
            fail("같은 값 다시 쓰기 확인 실패: \(error)")
        }

        session.start(pid: ProcessInfo.processInfo.processIdentifier, outputPath: file.url.path)

        // 약 50ms마다 감시한다. 한 번에 하는 일은 IORegistry 속성 두 개를 읽는 정도다.
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { session.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        _ = signalSources  // 프로세스가 끝날 때까지 붙잡아 둔다.
        readStandardInput(into: session)
    }

    /// 표준 입력은 다른 스레드에서 읽고, 한 줄씩 메인으로 보낸다. EOF는 종료다.
    @MainActor
    private static func readStandardInput(into session: DirectSession) {
        let thread = Thread {
            while let line = readLine(strippingNewline: true) {
                DispatchQueue.main.async { MainActor.assumeIsolated { session.handle(line: line) } }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { session.terminate(.eof) } }
        }
        thread.start()
    }
}

/// events.csv에 쓰는 실제 기록 파일
@MainActor
private final class FileSink: DirectEventSink {
    let file: EventLogFile

    init(file: EventLogFile) {
        self.file = file
    }

    func write(_ row: DirectEventRow) throws {
        try file.write(line: row.line(formatter: file.formatter))
    }
}
