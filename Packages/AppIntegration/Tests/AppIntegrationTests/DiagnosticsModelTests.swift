import Foundation
import Testing
@testable import AppIntegration
@testable import SystemBridge

// NFR-5 진단 모델 (#101). 진단 실행과 저장 폴더를 가짜로 바꿔 시험한다. 클립보드(`copyText`)는 사용자의 클립보드를 건드리므로 시험하지 않는다.

private let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)

/// 결론에 필요한 만큼만 채운 보고서
private func makeReport(
    _ results: [(DiagnosticImpact, DiagnosticResult)] = [(.boost, .ok(detail: nil))],
    build: String = "26B131",
    date: Date = fixedDate
) -> DiagnosticsReport {
    DiagnosticsReport(
        osVersion: "27.2.1 (\(build))",
        osBuild: build,
        model: "MacBookPro18,1",
        date: date,
        items: results.enumerated().map { index, entry in
            DiagnosticItem(kind: .symbol, name: "Name\(index)", impact: entry.0, result: entry.1)
        }
    )
}

private let allPresent = makeReport()
private let boostMissing = makeReport([(.boost, .missing), (.osdLook, .ok(detail: nil))])
private let boostFailedOnly = makeReport([(.boost, .failed("내장 디스플레이 없음")), (.boost, .failed("AppleCLCD2 없음")), (.osdLook, .ok(detail: nil))])
private let boostOKButMissing = makeReport([(.boost, .ok(detail: nil)), (.smoothnessHDRAuto, .missing)])

/// 진단 실행을 손으로 끝내는 가짜. `run`은 `release`를 부를 때까지 기다린다.
@MainActor
private final class StubRun {
    private(set) var callCount = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    var nextReport: DiagnosticsReport

    init(_ report: DiagnosticsReport = allPresent) {
        nextReport = report
    }

    func run() async -> DiagnosticsReport {
        callCount += 1
        await withCheckedContinuation { waiters.append($0) }
        return nextReport
    }

    /// `count`번째 `run`이 시작해서 기다릴 때까지 양보한다. (앞 `run`은 `release`로 이미 끝났다)
    func waitUntilStarted(_ count: Int = 1) async {
        while callCount < count || waiters.isEmpty { await Task.yield() }
    }

    func release() {
        let current = waiters
        waiters = []
        for waiter in current { waiter.resume() }
    }
}

/// 테스트마다 따로 쓰는 임시 폴더
private func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "DiagnosticsModelTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func formatted(_ pattern: String, _ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = pattern
    return formatter.string(from: date)
}

@Suite("진단 모델")
@MainActor
struct DiagnosticsModelTests {
    private func makeModel(_ stub: StubRun, directory: URL = FileManager.default.temporaryDirectory) -> DiagnosticsModel {
        DiagnosticsModel(run: { await stub.run() }, saveDirectory: directory)
    }

    // 12
    @Test("refresh()를 도는 중에 또 불러도 한 번만 돈다. 끝나면 isRunning이 false다")
    func refreshOnce() async {
        let stub = StubRun()
        let model = makeModel(stub)
        #expect(model.report == nil)
        #expect(!model.isRunning)

        model.refresh()
        #expect(model.isRunning)
        let task = model.runningTask
        await stub.waitUntilStarted()
        model.refresh()
        model.refresh()
        #expect(stub.callCount == 1)

        stub.release()
        await task?.value
        #expect(!model.isRunning)
        #expect(model.report == allPresent)
        #expect(stub.callCount == 1)
    }

    @Test("끝난 뒤 다시 refresh()하면 새로 돈다")
    func refreshAgainAfterFinish() async {
        let stub = StubRun()
        let model = makeModel(stub)
        model.refresh()
        await stub.waitUntilStarted()
        let first = model.runningTask
        stub.release()
        await first?.value

        stub.nextReport = boostMissing
        model.refresh()
        await stub.waitUntilStarted(2)
        let second = model.runningTask
        stub.release()
        await second?.value
        #expect(stub.callCount == 2)
        #expect(model.report == boostMissing)
    }

    // 13
    @Test("suggestsOSChange가 true면 startupBoostProblem이 true, 다음 결과가 allPresent면 false")
    func startupBoostProblemFollowsReport() async {
        let stub = StubRun(boostMissing)
        let model = makeModel(stub)
        #expect(!model.startupBoostProblem)   // 결과가 없는 동안은 false

        model.refresh()
        await stub.waitUntilStarted()
        let first = model.runningTask
        stub.release()
        await first?.value
        #expect(model.report?.suggestsOSChange == true)
        #expect(model.startupBoostProblem)

        stub.nextReport = allPresent
        model.refresh()
        await stub.waitUntilStarted(2)
        let second = model.runningTask
        stub.release()
        await second?.value
        #expect(!model.startupBoostProblem)
    }

    // 14
    @Test("boostOKButMissing이면 startupBoostProblem은 false다")
    func otherImpactIsNotAStartupProblem() async {
        let stub = StubRun(boostOKButMissing)
        let model = makeModel(stub)
        model.refresh()
        await stub.waitUntilStarted()
        let task = model.runningTask
        stub.release()
        await task?.value
        #expect(model.report?.conclusion == .boostOKButMissing([.smoothnessHDRAuto]))
        #expect(!model.startupBoostProblem)
    }

    @Test("boostMissing이지만 failed만 있으면 startupBoostProblem은 false다(탭에만 보인다)")
    func failedOnlyIsNotAStartupProblem() async {
        let stub = StubRun(boostFailedOnly)
        let model = makeModel(stub)
        model.refresh()
        await stub.waitUntilStarted()
        let task = model.runningTask
        stub.release()
        await task?.value
        #expect(model.report?.conclusion == .boostMissing)
        #expect(model.report?.suggestsOSChange == false)
        #expect(!model.startupBoostProblem)
    }

    // 15
    @Test("saveToFile: <빌드>-<날짜>/diagnostics-<시각>.txt에 text가 그대로 들어간다")
    func saveWritesText() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = makeReport([(.boost, .ok(detail: "슬라이더 0.8125")), (.osdLook, .missing)])
        let stub = StubRun(report)
        let model = makeModel(stub, directory: directory)
        model.refresh()
        await stub.waitUntilStarted()
        let task = model.runningTask
        stub.release()
        await task?.value

        let url = try model.saveToFile().get()
        let expectedFolder = "26B131-\(formatted("yyyyMMdd", fixedDate))"
        let expectedFile = "diagnostics-\(formatted("HHmmss", fixedDate)).txt"
        #expect(url.deletingLastPathComponent().lastPathComponent == expectedFolder)
        #expect(url.lastPathComponent == expectedFile)
        #expect(url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL)
        #expect(try String(contentsOf: url, encoding: .utf8) == report.text)
    }

    @Test("saveToFile: 같은 이름이 있으면 실패하고 기존 파일은 그대로다")
    func saveDoesNotOverwrite() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let stub = StubRun(allPresent)
        let model = makeModel(stub, directory: directory)
        model.refresh()
        await stub.waitUntilStarted()
        let task = model.runningTask
        stub.release()
        await task?.value

        let url = try model.saveToFile().get()
        try Data("손으로 바꾼 내용".utf8).write(to: url)

        let second = model.saveToFile()
        guard case .failure(let error) = second else {
            Issue.record("같은 이름이 있는데 저장에 성공했다")
            return
        }
        #expect((error as? CocoaError)?.code == .fileWriteFileExists)
        #expect(try String(contentsOf: url, encoding: .utf8) == "손으로 바꾼 내용")
    }

    @Test("saveToFile: 결과가 없으면 noReport로 실패하고 폴더도 만들지 않는다")
    func saveWithoutReport() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = makeModel(StubRun(), directory: directory)
        guard case .failure(let error) = model.saveToFile() else {
            Issue.record("결과가 없는데 저장에 성공했다")
            return
        }
        #expect(error as? DiagnosticsSaveError == .noReport)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test("saveToFile: 저장 폴더가 아직 없어도 만든다")
    func saveCreatesMissingFolders() async throws {
        let base = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let directory = base.appending(path: "bright-data/os-check", directoryHint: .isDirectory)
        let stub = StubRun(allPresent)
        let model = makeModel(stub, directory: directory)
        model.refresh()
        await stub.waitUntilStarted()
        let task = model.runningTask
        stub.release()
        await task?.value

        let url = try model.saveToFile().get()
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test("폴더 이름의 빌드는 경로를 벗어나지 못한다")
    func safeNameBlocksPathTricks() {
        #expect(DiagnosticsModel.safeName("26B131") == "26B131")
        #expect(DiagnosticsModel.safeName("../../etc") == ".._.._etc")
        #expect(DiagnosticsModel.safeName("a/b") == "a_b")
        #expect(DiagnosticsModel.safeName("..") == "unknown")
        #expect(DiagnosticsModel.safeName("") == "unknown")
    }
}
