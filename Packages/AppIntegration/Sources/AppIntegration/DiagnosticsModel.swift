import AppKit
import Foundation
import Observation
import SystemBridge

// 설정 창 "진단" 탭과 메뉴의 한 줄이 보는 값 (NFR-5 S1, #101).
// 확인 자체는 SystemBridge의 `PrivateAPIDiagnostics`가 한다. 여기서는 결과를 들고, 돌리고, 복사·저장한다.
// 앱과 AppIntegration은 비공개 API를 직접 부르지 않는다(P3). SystemBridge 공개 타입만 쓴다.
// 컨트롤러(상태 머신·엔진 흐름)와는 따로 둔다. 진단은 밝기를 바꾸지 않는다.

/// "파일로 저장"이 실패한 이유 중 파일 시스템 오류가 아닌 것
public enum DiagnosticsSaveError: Error, Equatable, LocalizedError {
    /// 아직 확인한 결과가 없다.
    case noReport

    public var errorDescription: String? {
        switch self {
        case .noReport: "아직 확인한 결과가 없습니다"
        }
    }
}

@MainActor
@Observable
public final class DiagnosticsModel {
    /// 마지막으로 확인한 결과. 아직 없으면 nil
    public private(set) var report: DiagnosticsReport?
    /// 확인이 돌고 있는가
    public private(set) var isRunning = false

    /// 마지막 결과(시작 때 돌린 것, 또는 그 뒤 "다시 확인")가 macOS 변화 신호인가(`DiagnosticsReport.suggestsOSChange`). 메뉴가 본다.
    /// 부스트 항목의 이름이 없거나 다를 때(또는 DisplayServices 프레임워크가 없을 때)만 true다.
    /// 확인을 못 한 경우(실패)는 false이고 탭에만 보인다. 다시 확인해서 통과하면 false로 돌아간다.
    public var startupBoostProblem: Bool {
        report?.suggestsOSChange ?? false
    }

    @ObservationIgnored private let run: () async -> DiagnosticsReport
    /// 복사·저장 글 끝에 붙일 앱 상태(PR 2). nil이면 붙이지 않는다. 글을 만드는 때(복사·저장)에 부르므로 그 순간의 값이다.
    @ObservationIgnored private let appState: (@MainActor () -> AppStateReport)?
    @ObservationIgnored private let saveDirectory: URL
    /// 돌고 있는 확인. 테스트가 끝나기를 기다릴 때 쓴다.
    @ObservationIgnored private(set) var runningTask: Task<Void, Never>?

    /// - Parameters:
    ///   - run: 진단 실행. 테스트가 가짜를 넣는다.
    ///   - appState: 복사·저장 글 끝의 "앱 상태" 4줄을 만들 값. 앱이 컨트롤러와 프리셋 읽기로 넘긴다. nil이면 4줄이 없다.
    ///   - saveDirectory: "파일로 저장"의 바탕 폴더. 테스트는 임시 폴더를 쓴다.
    public init(
        run: @escaping () async -> DiagnosticsReport = { await PrivateAPIDiagnostics.run() },
        appState: (@MainActor () -> AppStateReport)? = nil,
        saveDirectory: URL = DiagnosticsModel.defaultSaveDirectory
    ) {
        self.run = run
        self.appState = appState
        self.saveDirectory = saveDirectory
    }

    /// `~/bright-data/os-check`
    public static var defaultSaveDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "bright-data/os-check", directoryHint: .isDirectory)
    }

    /// 확인을 시작한다. 이미 돌고 있으면 아무것도 하지 않는다. 끝나면 `report`가 바뀐다.
    public func refresh() {
        guard !isRunning else { return }
        isRunning = true
        // 이 클래스는 메인 액터라서, 여기서 만든 `Task`도 메인 액터에서 돈다.
        // `await run()` 동안은 메인 스레드를 쥐지 않고 기다린다.
        runningTask = Task {
            let report = await run()
            self.report = report
            isRunning = false
            runningTask = nil
            log(report)
        }
    }

    /// 복사·저장하는 글: `report.text` 다음에 "앱 상태" 4줄(기종, 엔진, 프리셋, N100). 결과가 없으면 nil.
    /// 4줄은 이 글에만 있고 설정 > 진단 탭 화면에는 보이지 않는다(화면은 항목 줄과 결론만 보인다).
    public func text() -> String? {
        guard let report else { return nil }
        guard let appState else { return report.text }
        return ([report.text] + appState().lines).joined(separator: "\n")
    }

    /// 결과 글(`text()`)을 클립보드에 넣는다. 결과가 없으면 아무것도 하지 않는다.
    public func copyText() {
        guard let text = text() else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// `<saveDirectory>/<macOS 빌드>-<yyyyMMdd>/diagnostics-<HHmmss>.txt`에 결과 글(`text()`)을 쓴다.
    /// 폴더가 없으면 만든다. 같은 이름의 파일이 있으면 덮어쓰지 않고 실패를 돌려준다.
    /// 날짜와 시각은 확인한 시각(`report.date`)이고, 이 Mac의 시간대로 쓴다.
    public func saveToFile() -> Result<URL, any Error> {
        guard let report, let text = text() else { return .failure(DiagnosticsSaveError.noReport) }
        let folder = saveDirectory.appending(
            path: "\(Self.safeName(report.osBuild))-\(Self.format("yyyyMMdd", report.date))", directoryHint: .isDirectory
        )
        let file = folder.appending(path: "diagnostics-\(Self.format("HHmmss", report.date)).txt", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // `.withoutOverwriting`: 같은 이름이 있으면 쓰지 않고 오류를 던진다.
            try Data(text.utf8).write(to: file, options: .withoutOverwriting)
        } catch {
            AppLog.diagnostics.error("진단 결과를 저장하지 못함: \(error.localizedDescription, privacy: .public)")
            return .failure(error)
        }
        AppLog.diagnostics.notice("진단 결과를 저장함: \(file.path, privacy: .public)")
        return .success(file)
    }

    // MARK: - 내부

    /// 로그 한 줄: 결론과 `.ok`가 아닌 항목 이름
    private func log(_ report: DiagnosticsReport) {
        let problems = report.items.filter { !$0.result.isOK }.map(\.name)
        AppLog.diagnostics.notice(
            "진단: \(String(describing: report.conclusion), privacy: .public), macOS \(report.osVersion, privacy: .public), 문제 \(problems.joined(separator: ","), privacy: .public)"
        )
    }

    /// 폴더 이름에 쓰는 빌드 문자열. 경로를 벗어나지 못하게 글자·숫자·`-_.` 밖은 `_`로 바꾼다.
    /// 점으로만 된 이름(`..`)도 막는다.
    static func safeName(_ text: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.")
        let cleaned = String(text.map { allowed.contains($0) ? $0 : "_" })
        return cleaned.allSatisfy { $0 == "." } ? "unknown" : cleaned
    }

    private static func format(_ pattern: String, _ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
