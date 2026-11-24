import Foundation
import LabSupport

/// B 엔진 시험 도구. 화면을 바꾸므로 사용자가 화면을 보며 직접 실행한다. (#22)
///
///     swift run overlay-lab [시작 인자]
///     swift run overlay-lab patterns <폴더>
///
/// 실행 방법과 안전 수칙: docs/research/b-engine-prototype.md §1
@main
struct OverlayLab {
    @MainActor
    static func main() {
        switch LabInvocation.parse(Array(CommandLine.arguments.dropFirst())) {
        case .failure(let error):
            Console.error("overlay-lab: \(error)")
            Console.error(LabInvocation.usage)
            exit(LabExitCode.usage)
        case .success(.help):
            Console.line(LabInvocation.usage)
            exit(LabExitCode.normal)
        case .success(.patterns(let folder)):
            writePatterns(to: folder)
        case .success(.run(let options)):
            Lab.run(options)
        }
    }

    /// 내장 화면 화소 크기의 패턴 PNG를 만든다. 화면을 바꾸지 않는다.
    private static func writePatterns(to folder: String) -> Never {
        guard let size = BuiltInScreen.pixelSize() else {
            Console.error("overlay-lab: 내장 디스플레이를 찾지 못했다")
            exit(LabExitCode.failure)
        }
        let url = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true)
        do {
            let written = try Patterns.write(to: url, width: size.width, height: size.height)
            Console.line("패턴 \(written.count)개, \(size.width) × \(size.height)px:")
            written.forEach { Console.line("  \($0.path)") }
            exit(LabExitCode.normal)
        } catch {
            Console.error("overlay-lab: \(error)")
            exit(LabExitCode.failure)
        }
    }
}
