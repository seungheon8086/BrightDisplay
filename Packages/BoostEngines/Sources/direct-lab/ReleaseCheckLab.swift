import AppKit
import BoostEngines
import Foundation
import IOKit
import IOKit.pwr_mgt
import LabSupport
import SystemBridge

/// `swift run direct-lab release-check [--rounds N] [--out <폴더>]` (Refs #88)
///
/// 사용자는 실행만 한다. 시작 조건을 확인하고 `ReleaseCheckSession`을 4ms 타이머로 돌린다. 화면 밝기를 바꾼다.
/// 실행 방법과 판정 기준: docs/research/d-engine-lab.md §10
@MainActor
enum ReleaseCheckLab {
    /// 프로세스가 끝날 때까지 타이머를 붙잡는다.
    private static var timer: (any DispatchSourceTimer)?

    /// 돌아오지 않는다. 시작 조건 중 하나라도 안 되면 **쓰기 전에** 끝낸다(코드 1).
    static func run(_ options: ReleaseCheckOptions) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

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

        // 2. 기록 파일(events.csv, samples.csv)
        let folder = options.outputFolder.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? ReleaseCheckPlan.defaultFolder(home: FileManager.default.homeDirectoryForCurrentUser, now: Date())
        let eventFile: EventLogFile
        let files: ReleaseFiles
        do {
            eventFile = try EventLogFile(folder: folder, columns: DirectEventRow.columns)
            files = try ReleaseFiles(folder: folder)
        } catch {
            fail("\(error)")
        }

        // 3. 슬라이더 심볼과 CanChange (아직 쓰지 않는다)
        let slider: DisplayServicesSlider
        do {
            slider = try DisplayServicesSlider(display: display)
        } catch {
            fail("DisplayServices를 쓸 수 없다: \(error)")
        }
        guard slider.canChange() else { fail("DisplayServicesCanChangeBrightness가 거짓이다") }
        let position: Float
        do {
            position = try slider.get()
        } catch {
            fail("슬라이더를 읽을 수 없다: \(error)")
        }

        // 4. DisplayBrightnessCap과 자동 밝기(다른 큐에서 읽고, 결과는 메인에서 받는다)
        Console.line("CoreBrightness 상태(DisplayBrightnessCap, 자동 밝기)를 읽는 중…")
        CoreBrightnessStatusReader().read { result in
            let passed: ReleaseStartupCheck.Passed
            switch ReleaseStartupCheck.evaluate(result) {
            case .failure(let failure): fail(failure.description)
            case .success(let value): passed = value
            }
            passed.warnings.forEach { Console.error("direct-lab release-check: 경고: \($0)") }
            let startup = ReleaseStartup(level: level, cap: cap, slider: position, displayBrightnessCap: passed.displayBrightnessCap)
            begin(options, startup: startup, framebuffer: framebuffer, slider: slider, eventFile: eventFile, files: files)
        }
        app.run()
        exit(LabExitCode.normal)  // run()은 돌아오지 않지만 타입을 맞추려고 둔다.
    }

    private static func fail(_ message: String) -> Never {
        Console.error("direct-lab release-check: \(message) → 아무것도 쓰지 않고 종료(코드 \(LabExitCode.failure))")
        exit(LabExitCode.failure)
    }

    /// 긴급 키와 신호를 준비하고 진행을 시작한다.
    private static func begin(
        _ options: ReleaseCheckOptions, startup: ReleaseStartup, framebuffer: RegistryFramebuffer,
        slider: DisplayServicesSlider, eventFile: EventLogFile, files: ReleaseFiles
    ) {
        let clock = ContinuousClock()
        let origin = clock.now
        let scaleReader = BrightnessScaleReader()
        let session = ReleaseCheckSession(
            options: options, startup: startup, framebuffer: framebuffer, slider: slider,
            scale: { scaleReader.read() }, capReader: CoreBrightnessCapReader(), host: LiveReleaseHost(),
            events: ReleaseEventSink(file: eventFile), output: files,
            now: {
                let elapsed = origin.duration(to: clock.now).components
                return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            },
            say: { Console.line($0) }, sayError: { Console.error($0) }, onExit: { exit($0) }
        )

        // 긴급 키와 신호. DirectSafety.installed가 프로세스가 끝날 때까지 붙잡는다.
        let status = DirectSafety.install(
            onHotKey: { session.terminate(.hotkey) },
            onSignal: { session.terminate(.signal($0)) }
        )
        if status != noErr { fail("⌃⌥⌘B 등록 실패(OSStatus \(status))") }

        session.start(pid: ProcessInfo.processInfo.processIdentifier, folderPath: eventFile.url.deletingLastPathComponent().path)

        // 4ms마다 진행하고 읽는다. 메인 큐 타이머라 읽기 객체(@MainActor)를 그대로 쓴다.
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(
            deadline: .now(),
            repeating: .microseconds(Int(ReleaseCheckPlan.fastSampleSeconds * 1_000_000)),
            leeway: .microseconds(500)
        )
        source.setEventHandler { MainActor.assumeIsolated { session.tick() } }
        source.resume()
        timer = source
    }
}

/// events.csv에 쓰는 실제 기록 파일
@MainActor
private final class ReleaseEventSink: DirectEventSink {
    let file: EventLogFile

    init(file: EventLogFile) {
        self.file = file
    }

    func write(_ row: DirectEventRow) throws {
        try file.write(line: row.line(formatter: file.formatter))
    }
}

/// samples.csv(한 줄씩 바로 씀, LF)와 summary.txt. 이미 있는 파일은 덮어쓰지 않는다.
@MainActor
final class ReleaseFiles: ReleaseCheckOutput {
    let samplesURL: URL
    let summaryURL: URL
    private let handle: FileHandle
    private let formatter = TimestampFormatter()

    /// 폴더는 `EventLogFile`이 이미 만들었다.
    init(folder: URL) throws(EventLogFile.OpenError) {
        samplesURL = folder.appendingPathComponent("samples.csv")
        summaryURL = folder.appendingPathComponent("summary.txt")
        let fileManager = FileManager.default
        for url in [samplesURL, summaryURL] where fileManager.fileExists(atPath: url.path) {
            throw .alreadyExists(url.path)
        }
        guard fileManager.createFile(atPath: samplesURL.path, contents: nil),
              let handle = FileHandle(forWritingAtPath: samplesURL.path)
        else {
            throw .cannotCreate(samplesURL.path, underlying: "파일을 열지 못했다")
        }
        self.handle = handle
        do {
            try handle.write(contentsOf: Data((csvLine(ReleaseSampleRow.columns) + "\n").utf8))
        } catch {
            throw .cannotCreate(samplesURL.path, underlying: error.localizedDescription)
        }
    }

    func write(sample: ReleaseSampleRow) throws {
        try handle.write(contentsOf: Data((sample.line(formatter: formatter) + "\n").utf8))
    }

    func write(summary: String) throws {
        try Data((summary + "\n").utf8).write(to: summaryURL, options: .withoutOverwriting)
    }
}

/// `AppleCLCD2`의 `Brightness_Scale`을 **읽기만** 한다. 공개 IOKit 함수만 쓴다. 없거나 못 읽으면 nil(실패로 보지 않는다).
/// 찾는 방법은 `RegistryFramebuffer`와 같다(이름이 `disp0`인 서비스의 자식 중 `AppleCLCD2`).
@MainActor
final class BrightnessScaleReader {
    static let key = "Brightness_Scale"
    private let entry: io_registry_entry_t

    init() {
        entry = Self.findFramebuffer() ?? IO_OBJECT_NULL
    }

    deinit {
        if entry != IO_OBJECT_NULL { IOObjectRelease(entry) }
    }

    func read() -> Double? {
        guard entry != IO_OBJECT_NULL,
              let value = IORegistryEntryCreateCFProperty(entry, Self.key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        else { return nil }
        return (value as? NSNumber)?.doubleValue
    }

    private static func findFramebuffer() -> io_registry_entry_t? {
        let parent = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("disp0"))
        guard parent != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(parent) }
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryGetChildIterator(parent, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let child = IOIteratorNext(iterator), child != IO_OBJECT_NULL {
            if IOObjectConformsTo(child, "AppleCLCD2") != 0 { return child }
            IOObjectRelease(child)
        }
        return nil
    }
}

/// 메뉴바 앱 끄고 켜기와 화면 잠자기 막기. 공개 API(`NSRunningApplication`, `NSWorkspace`, IOKit 전원 관리)만 쓴다.
/// probe `RampAppControl`·`RampWakeLock`과 같은 방식이고, probe에 의존하지 않으려고 따로 둔다.
@MainActor
final class LiveReleaseHost: ReleaseCheckHost {
    private let bundleID: String
    /// 끄기 전에 기억한 앱 위치. 같은 빌드(DerivedData 등)를 다시 켜려는 것이다.
    private var appURL: URL?
    private var assertion: IOPMAssertionID = 0

    init(bundleID: String = ReleaseCheckPlan.appBundleID) {
        self.bundleID = bundleID
    }

    func isAppRunning() -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { !$0.isTerminated }
    }

    func quitApp() {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            if appURL == nil { appURL = app.bundleURL }
            app.terminate()
        }
    }

    func relaunchApp(completion: @escaping @MainActor (String?) -> Void) {
        guard let url = appURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            completion("앱을 찾을 수 없음")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            let message = error?.localizedDescription
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(message) } }
        }
    }

    func acquireWakeLock() -> String? {
        guard assertion == 0 else { return nil }
        let status = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn), "direct-lab release-check" as CFString, &assertion
        )
        return status == kIOReturnSuccess ? nil : "IOReturn \(status)"
    }

    func releaseWakeLock() {
        guard assertion != 0 else { return }
        IOPMAssertionRelease(assertion)
        assertion = 0
    }
}
