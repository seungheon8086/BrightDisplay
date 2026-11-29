import AppKit
import Foundation

// `probe ramp-suite`의 기다리기와 앱 끄고 켜기. 모두 메인 스레드에서 런 루프를 돌리며 기다린다. (#88)

@MainActor
enum RampWait {
    /// 멈춤 요청이 왔는지.
    static var stopRequested: Bool { rampStopRequested.load(ordering: .relaxed) }

    /// 런 루프를 한 번 돌린다(슬라이더 타이머 등을 처리).
    static func step() {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    }

    /// 초만큼 기다린다. 멈춤 요청이 오면 바로 false.
    @discardableResult
    static func seconds(_ seconds: Double) -> Bool {
        let end = MachClock.nowNanoseconds() + UInt64(seconds * 1e9)
        while !stopRequested, MachClock.nowNanoseconds() < end { step() }
        return !stopRequested
    }

    /// 조건이 참이 될 때까지 기다린다. 시간이 지나거나 멈춤 요청이 오면 false.
    static func until(timeout: Double, _ condition: () -> Bool) -> Bool {
        let end = MachClock.nowNanoseconds() + UInt64(timeout * 1e9)
        while !condition() {
            if stopRequested || MachClock.nowNanoseconds() >= end { return false }
            step()
        }
        return true
    }
}

/// 켜고 끄는 대상 앱. 공개 API(`NSRunningApplication`, `NSWorkspace`)만 쓴다.
@MainActor
struct RampAppControl {
    static let defaultBundleID = "io.github.seungheon8086.AlwaysBrightDisplay"

    let bundleID: String
    /// 못 찾았으면 nil(켤 수 없다).
    let url: URL?

    /// `--app` 경로가 있으면 그 번들에서, 없으면 기본 번들 ID로 찾는다.
    static func resolve(appPath: String?) -> RampAppControl {
        if let appPath {
            let url = URL(fileURLWithPath: (appPath as NSString).expandingTildeInPath)
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else {
                return RampAppControl(bundleID: defaultBundleID, url: nil)
            }
            return RampAppControl(bundleID: id, url: url)
        }
        return RampAppControl(
            bundleID: defaultBundleID, url: NSWorkspace.shared.urlForApplication(withBundleIdentifier: defaultBundleID)
        )
    }

    var isRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { !$0.isTerminated }
    }

    /// 끄기를 요청하고 `timeout`초 안에 꺼지는지 본다.
    func terminate(timeout: Double) -> Bool {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) { app.terminate() }
        return RampWait.until(timeout: timeout) { !isRunning }
    }

    /// 켠다. 못 켜면 이유. 켠 뒤 기다리는 일은 부르는 쪽이 한다.
    func launch(timeout: Double) -> String? {
        guard let url else { return "앱을 찾을 수 없음" }
        let box = LaunchResult()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { @Sendable _, error in
            box.finish(error: error?.localizedDescription)
        }
        guard RampWait.until(timeout: timeout, { box.isDone }) else {
            return RampWait.stopRequested ? "멈춤 요청" : "\(Int(timeout))초 안에 켜지지 않음"
        }
        if let error = box.error { return "켜지 못함 (\(error))" }
        return nil
    }
}

/// `openApplication`의 완료 알림은 아무 스레드에서나 오므로 잠금으로 지킨다.
private final class LaunchResult: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private var message: String?

    func finish(error: String?) {
        lock.withLock {
            done = true
            message = error
        }
    }

    var isDone: Bool { lock.withLock { done } }
    var error: String? { lock.withLock { message } }
}
