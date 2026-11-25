import AppKit
import Carbon
import Foundation
import LabSupport
import SystemBridge

/// 밝기 키 입력 시험 도구 (R6 B). 키 입력을 바꿀 수 있으므로 사용자가 직접 실행한다.
///
///     swift run key-lab [--swallow none|up|down|all] [--out <폴더>]
///
/// SystemBridge의 공개 API(`BrightnessKeyTap`, `DisplayServicesSlider` 읽기)와 LabSupport만 쓴다.
/// 밝기를 쓰지 않는다. 시험 방법: `docs/research/brightness-keys.md`
@main
struct KeyLab {
    @MainActor
    static func main() {
        switch KeyLabInvocation.parse(Array(CommandLine.arguments.dropFirst())) {
        case .failure(let error):
            Console.error("key-lab: \(error)")
            Console.error(KeyLabInvocation.usage)
            exit(LabExitCode.usage)
        case .success(.help):
            Console.line(KeyLabInvocation.usage)
            exit(LabExitCode.normal)
        case .success(.run(let options)):
            run(options)
        }
    }

    /// NSApplication(Dock 아이콘 없음)의 런 루프에서 돈다. 탭 콜백과 긴급 키가 메인 런 루프로 오기 때문이다.
    @MainActor
    private static func run(_ options: KeyLabOptions) -> Never {
        func fail(_ message: String) -> Never {
            Console.error("key-lab: \(message) → 탭을 만들지 않고 종료(코드 \(LabExitCode.failure))")
            exit(LabExitCode.failure)
        }

        if options.swallow != .none {
            Console.line("""
                ⚠️ 삼킴 모드(\(options.swallow.rawValue)): 해당 밝기 키가 macOS에 가지 않을 수 있다.
                풀려면 quit, ⌃⌥⌘B, Ctrl+C 중 하나. 마지막 키 뒤 \(KeyLabSession.autoExit.components.seconds)초에 저절로 끝난다.
                시작하려면 Enter, 그만두려면 Ctrl+C
                """)
            guard readLine() != nil else { exit(LabExitCode.normal) }
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let folder = options.outputFolder.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? EventLogFile.defaultFolder(tool: "key-lab", now: Date())
        let file: EventLogFile
        do {
            file = try EventLogFile(folder: folder, columns: KeyLabRow.columns)
        } catch {
            fail("\(error)")
        }

        // 슬라이더는 읽기만 한다. 못 불러오면 slider 열이 빈 칸이다.
        let slider = builtInDisplayID().flatMap { try? DisplayServicesSlider(display: $0) }
        let tap = BrightnessKeyTap(observeKeyCodeEvents: true)
        let session = KeyLabSession(
            tap: tap, swallow: options.swallow, sink: FileSink(file: file),
            readSlider: { try? slider?.get() },
            schedule: { delay, action in
                let timer = Timer(timeInterval: delay.timeInterval, repeats: false) { _ in
                    MainActor.assumeIsolated { action() }
                }
                RunLoop.main.add(timer, forMode: .common)
                return { timer.invalidate() }
            },
            say: { Console.line($0) }, sayError: { Console.error($0) }, onExit: { exit($0) }
        )

        let status = KeyLabSafety.install(
            onHotKey: { session.terminate(.hotkey) },
            onSignal: { session.terminate(.signal($0)) }
        )
        if status != noErr { fail("⌃⌥⌘B 등록 실패(OSStatus \(status))") }

        if session.start(pid: ProcessInfo.processInfo.processIdentifier, outputPath: file.url.path) {
            readStandardInput(into: session)
        }
        app.run()
        exit(LabExitCode.normal)  // run()은 돌아오지 않지만 타입을 맞추려고 둔다.
    }

    /// 표준 입력은 다른 스레드에서 읽고, 한 줄씩 메인으로 보낸다. EOF는 종료다.
    @MainActor
    private static func readStandardInput(into session: KeyLabSession) {
        let thread = Thread {
            while let line = readLine(strippingNewline: true) {
                DispatchQueue.main.async { MainActor.assumeIsolated { session.handle(line: line) } }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { session.terminate(.eof) } }
        }
        thread.start()
    }
}

@MainActor
private final class FileSink: KeyLabSink {
    let file: EventLogFile

    init(file: EventLogFile) {
        self.file = file
    }

    func append(_ row: KeyLabRow) throws {
        try file.write(line: row.line(formatter: file.formatter))
    }
}

/// 긴급 키 ⌃⌥⌘B와 SIGINT·SIGTERM 소스를 프로세스가 끝날 때까지 붙잡아 둔다. direct-engine-lab `EngineLabSafety`와 같은 방식이다.
@MainActor
final class KeyLabSafety {
    private(set) static var installed: KeyLabSafety?

    let hotKey: EmergencyHotKey
    let signalSources: [any DispatchSourceSignal]

    private init(hotKey: EmergencyHotKey, signalSources: [any DispatchSourceSignal]) {
        self.hotKey = hotKey
        self.signalSources = signalSources
    }

    /// 긴급 키 등록이 실패하면 신호는 건드리지 않고 OSStatus를 돌려준다(성공은 noErr).
    static func install(onHotKey: @escaping @MainActor () -> Void, onSignal: @escaping @MainActor (Int32) -> Void) -> OSStatus {
        let hotKey = EmergencyHotKey()
        let status = hotKey.register(onPress: onHotKey)
        guard status == noErr else { return status }
        let signals = [SIGINT, SIGTERM]
        let sources: [any DispatchSourceSignal] = signals.map { number in
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { onSignal(number) } }
            source.resume()
            return source
        }
        installed = KeyLabSafety(hotKey: hotKey, signalSources: sources)
        for number in signals {
            signal(number, SIG_IGN)
        }
        return noErr
    }
}

private extension Duration {
    var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
