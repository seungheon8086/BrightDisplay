import Foundation

/// 밝기 관련 값을 화면을 바꾸지 않고 읽어 기록하는 관찰 도구. (#8)
///
///     swift run probe snapshot
///     swift run probe watch > 파일.csv
@main
struct Probe {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        switch arguments {
        case ["snapshot"]:
            Snapshot.run(sources: [DisplayServicesSource(), ScreenSource(), RegistrySource(), CoreBrightnessSource()])
        case ["watch"]:
            Watch.run(fast: [DisplayServicesSource(), ScreenSource(), RegistrySource()], slow: CoreBrightnessSource())
        default:
            Output.errorLine("사용법: probe snapshot | probe watch > 파일.csv")
            exit(64)
        }
    }
}
