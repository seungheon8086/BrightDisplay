import AppKit
import BoostEngines
import Foundation
import LabSupport
import SystemBridge

/// D 엔진(`DirectEngine`) 실측 도구. 화면과 밝기를 바꾸므로 사용자가 화면을 보며 직접 실행한다. (#46)
///
///     swift run direct-engine-lab --native-max <nit> [--follow-auto-brightness] [--hdr-policy <back-off|stay>] [--skip-headroom-check] [--switch-preset] [--pretend-model <식별자>] [--out <폴더>]
///
/// `--hdr-policy stay`는 HDR이 보여도 물러나지 않는 시험용 정책이다(#102). 앱 동작과 다르다. 기본은 back-off(앱과 같음).
/// XDR 프리셋의 정책만 바꾼다. SDR 프리셋과 그 밖의 프리셋의 정책은 늘 기본(`StayWhileHDR`)이다.
/// `--switch-preset`은 부스트를 켤 때 XDR 프리셋을 SDR 프리셋으로 바꾸고 끌 때 되돌린다(#104). 원래 프리셋 ID는 메모리(`InMemoryPresetRestoreStore`)에만 적어 둔다.
/// `--pretend-model`은 엔진이 읽는 기종 식별자만 덮어쓴다(이 Mac에서 "모르는 기종" 길을 시험). 앱에는 넣지 않는다.
/// `--skip-headroom-check`는 NSScreen·CoreBrightness headroom 일치 확인(D2)을 끄고 NSScreen 값만 쓰는 시험용이다(#102 SDR 프리셋). 앱은 쓰지 않는다.
///
/// 엔진의 public API(`probe`, `apply`, `reset`, `onEvent`, `modelSupport`)만 쓴다. 실행 방법과 안전 수칙: docs/research/d-engine-lab.md §6
@main
struct DirectEngineLab {
    @MainActor
    static func main() {
        switch EngineLabInvocation.parse(Array(CommandLine.arguments.dropFirst())) {
        case .failure(let error):
            Console.error("direct-engine-lab: \(error)")
            Console.error(EngineLabInvocation.usage)
            exit(LabExitCode.usage)
        case .success(.help):
            Console.line(EngineLabInvocation.usage)
            exit(LabExitCode.normal)
        case .success(.run(let options)):
            run(options)
        }
    }

    /// NSApplication(Dock 아이콘 없음)의 런 루프에서 돈다. NSScreen EDR 값과 엔진 타이머가 메인 런 루프에서 갱신되기 때문이다(PR #44).
    @MainActor
    private static func run(_ options: EngineLabOptions) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        func fail(_ message: String) -> Never {
            Console.error("direct-engine-lab: \(message) → 아무것도 쓰지 않고 종료(코드 \(LabExitCode.failure))")
            exit(LabExitCode.failure)
        }

        let folder = options.outputFolder.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? EventLogFile.defaultFolder(tool: "direct-engine-lab", now: Date())
        let file: EventLogFile
        do {
            file = try EventLogFile(folder: folder, columns: EngineLabRow.columns)
        } catch {
            fail("\(error)")
        }

        let live = LiveDirectSystem()
        let system = RecordingDirectSystem(base: live, pretendModel: options.pretendModel)
        let engine = DirectEngine(
            configuration: DirectEngineConfiguration(
                nativeMaxNits: options.nativeMaxNits, followsSystemAutoBrightness: options.followsAutoBrightness,
                checksHeadroomAgreement: options.checksHeadroomAgreement,
                makeHDRPolicy: { options.hdrPolicy.makePolicy() },
                switchesPresetWhileBoosting: options.switchesPreset,
                // 메모리뿐이라 lab이 죽으면 되돌리지 않는다. 시작할 때 터미널에 알린다(`EngineLabSession.start`).
                presetRestoreStore: options.switchesPreset ? InMemoryPresetRestoreStore() : nil
            ),
            system: system
        )
        let session = EngineLabSession(
            engine: engine, system: system, screen: BuiltInScreenHeadroom(), sink: FileSink(file: file), hdrPolicy: options.hdrPolicy,
            // 도구 타이머는 엔진 예약 수에 섞이지 않게 감싸지 않은 시스템으로 건다(메인 런 루프의 Timer).
            schedule: { live.schedule(after: $0, $1) },
            say: { Console.line($0) }, sayError: { Console.error($0) }, onExit: { exit($0) }
        )

        // 긴급 키와 신호는 probe 전에 준비한다. EngineLabSafety.installed가 프로세스가 끝날 때까지 붙잡는다.
        let status = EngineLabSafety.install(
            onHotKey: { session.terminate(.hotkey) },
            onSignal: { session.terminate(.signal($0)) }
        )
        if status != noErr { fail("⌃⌥⌘B 등록 실패(OSStatus \(status))") }

        Task { @MainActor in
            Console.line("probe 중(DisplayBrightnessCap 읽기 약 1초)…")
            let started = await session.start(pid: ProcessInfo.processInfo.processIdentifier, outputPath: file.url.path)
            if started { readStandardInput(into: session) }
        }
        app.run()
        exit(LabExitCode.normal)  // run()은 돌아오지 않지만 타입을 맞추려고 둔다.
    }

    /// 표준 입력은 다른 스레드에서 읽고, 한 줄씩 메인으로 보낸다. 메인 런 루프를 막지 않는다. EOF는 종료다.
    @MainActor
    private static func readStandardInput(into session: EngineLabSession) {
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
private final class FileSink: EngineLabSink {
    let file: EventLogFile

    init(file: EventLogFile) {
        self.file = file
    }

    func append(_ row: EngineLabRow) throws {
        try file.write(line: row.line(formatter: file.formatter))
    }
}
