import AppKit

/// 밝기 관련 값을 화면을 바꾸지 않고 읽어 기록하는 관찰 도구. (#8)
///
///     swift run probe snapshot
///     swift run probe watch > 파일.csv
///     swift run probe watch --cbd-ms 250 > 파일.csv   (cbd.를 0.25초마다. 기본 1000)
///     swift run probe osd methods                      (OSD.framework 조사, 읽기만. #63)
///     swift run probe osd show --filled 8 --total 16   (기본 OSD를 띄움. 사용자가 직접 실행. #63)
///     swift run probe preset list [--keys]             (내장 디스플레이의 프리셋 칸을 읽음. 읽기만. #102)
///     swift run probe preset set <PresetUniqueID>      (프리셋을 한 번 바꾸고 확인함. 화면을 바꾸므로 사용자가 직접 실행. 되돌리기는 자동이 아님. #102)
///     swift run probe ramp [초]                        (밝기 변화 시간순 기록. 기본 30, 5–120. 읽기만 하지만 키 탭과 log stream을 쓰므로 사용자가 직접 실행. #88)
///     swift run probe ramp-suite [--app <앱 경로>]     (밝기 키를 합성해 6가지를 자동으로 재고 앱을 끄고 켬. 손쉬운 사용 권한 필요. 사용자가 직접 실행. #88)
///     swift run probe ramp-smooth                      (macOS 슬라이더를 직접 써서 밝기를 바꿈. 앱을 끄고 사용자가 직접 실행. #88)
@main
struct Probe {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        switch arguments {
        case ["snapshot"]:
            Snapshot.run(sources: [DisplayServicesSource(), ScreenSource(), RegistrySource(), CoreBrightnessSource()])
        case ["watch"]:
            watch(slowInterval: Watch.defaultSlowInterval)
        case let a where a.count == 3 && a[0] == "watch" && a[1] == "--cbd-ms":
            guard let ms = Int(a[2]), (100...10_000).contains(ms) else {
                Output.errorLine("probe: --cbd-ms는 100–10000 사이 정수(밀리초)")
                exit(64)
            }
            watch(slowInterval: .milliseconds(ms))
        case let a where a.first == "ramp":
            switch RampArguments.parse(Array(a.dropFirst())) {
            case .success(let parsed):
                exit(ramp(seconds: parsed.seconds))
            case .failure(let failure):
                Output.errorLine("probe: \(failure.message)")
                exit(64)
            }
        case let a where a.first == "ramp-suite":
            switch RampSuiteArguments.parse(Array(a.dropFirst())) {
            case .success(let parsed):
                exit(rampSuite(parsed))
            case .failure(let failure):
                Output.errorLine("probe: \(failure.message)")
                exit(64)
            }
        case let a where a.first == "ramp-smooth":
            switch RampSmoothArguments.parse(Array(a.dropFirst())) {
            case .success(let parsed):
                exit(rampSmooth(parsed))
            case .failure(let failure):
                Output.errorLine("probe: \(failure.message)")
                exit(64)
            }
        case let a where a.first == "osd":
            exit(OSDCommand.run(Array(a.dropFirst())))
        case let a where a.first == "preset":
            exit(presetCommand(Array(a.dropFirst())))
        default:
            Output.errorLine("사용법: probe snapshot | probe watch [--cbd-ms 밀리초] > 파일.csv | probe ramp [초] | probe ramp-suite [--app 앱 경로] | probe ramp-smooth | probe osd methods | probe osd show ... | probe preset list [--keys] | probe preset set <PresetUniqueID>")
            exit(64)
        }
    }

    /// NSApplication을 만들어 두어야 런 루프에서 화면 변경 알림을 받는다. Dock 아이콘은 띄우지 않는다.
    @MainActor
    private static func watch(slowInterval: Duration) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        Watch.run(fast: [DisplayServicesSource(), ScreenSource(), RegistrySource()], slow: CoreBrightnessSource(), slowInterval: slowInterval)
    }

    /// watch와 같이 NSApplication을 만들어 둔다(Dock 아이콘 없음). 런 루프는 `Ramp.run` 안에서 돈다.
    @MainActor
    private static func ramp(seconds: Int) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        return Ramp.run(seconds: seconds)
    }

    /// `ramp`와 같이 NSApplication을 만들어 둔다(Dock 아이콘 없음). 런 루프는 `RampSuite.run` 안에서 돈다.
    @MainActor
    private static func rampSuite(_ arguments: RampSuiteArguments) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        return RampSuite.run(arguments)
    }

    /// `ramp`와 같이 NSApplication을 만들어 둔다(Dock 아이콘 없음). NSScreen 값이 갱신되도록 `PresetCommand` 안에서 런 루프를 돌린다.
    @MainActor
    private static func presetCommand(_ arguments: [String]) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        return PresetCommand.run(arguments)
    }

    /// `ramp`와 같이 NSApplication을 만들어 둔다(Dock 아이콘 없음). 런 루프는 `RampSmooth.run` 안에서 돈다.
    @MainActor
    private static func rampSmooth(_ arguments: RampSmoothArguments) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        return RampSmooth.run(arguments)
    }
}
