import Foundation

/// `log stream`을 함께 띄워 통합 로그를 기록 폴더에 저장한다. 읽기만 한다. (#88)
/// 표준 출력은 파일에 바로 이어 붙여서, 도구가 중간에 끝나도 그때까지 쓴 줄은 남는다.
/// 로그는 파싱하지 않는다. 맞춰 보기는 `wall` 칸으로 따로 한다.
final class RampLogStream: @unchecked Sendable {
    static let executable = "/usr/bin/log"
    static let predicate =
        "(process == \"WindowServer\" AND eventMessage CONTAINS \"swap brightness\") OR "
        + "(process == \"corebrightnessd\" AND (eventMessage CONTAINS \"smoothing brightness\" OR eventMessage CONTAINS \"brightness update\"))"
    static let arguments = ["stream", "--level", "debug", "--style", "ndjson", "--predicate", predicate]

    /// `log stream`이 우리가 멈추기 전에 끝났을 때의 기록.
    struct EarlyExit: Equatable, Sendable {
        let ns: UInt64
        let status: Int32
    }

    private let lock = NSLock()
    private let process = Process()
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var stoppedByUs = false
    private var earlyExit: EarlyExit?

    /// 띄운다. 못 띄우면 이유를 돌려준다.
    func start(stdoutURL: URL, stderrURL: URL) -> Result<Void, ProbeFailure> {
        let manager = FileManager.default
        guard manager.createFile(atPath: stdoutURL.path, contents: nil),
              manager.createFile(atPath: stderrURL.path, contents: nil),
              let out = try? FileHandle(forWritingTo: stdoutURL),
              let err = try? FileHandle(forWritingTo: stderrURL)
        else { return .failure(ProbeFailure("로그 파일을 만들 수 없음")) }
        stdoutHandle = out
        stderrHandle = err

        process.executableURL = URL(fileURLWithPath: Self.executable)
        process.arguments = Self.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        process.terminationHandler = { [self] finished in
            let now = MachClock.nowNanoseconds()
            lock.withLock {
                if !stoppedByUs { earlyExit = EarlyExit(ns: now, status: finished.terminationStatus) }
            }
        }
        do {
            try process.run()
            return .success(())
        } catch {
            return .failure(ProbeFailure("log stream을 띄울 수 없음 (\(error.localizedDescription))"))
        }
    }

    /// 멈춘다. `terminate()` 뒤 1초 기다리고, 그래도 살아 있으면 SIGKILL. 우리가 멈추기 전에 끝났으면 그 기록을 돌려준다.
    func stop() -> EarlyExit? {
        lock.withLock { stoppedByUs = earlyExit == nil }
        if process.isRunning {
            process.terminate()
            let deadline = Date(timeIntervalSinceNow: 1)
            while process.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        try? stdoutHandle?.close()
        try? stderrHandle?.close()
        stdoutHandle = nil
        stderrHandle = nil
        return lock.withLock { earlyExit }
    }
}
