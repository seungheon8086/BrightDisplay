import BoostEngines
import Foundation
import SystemBridge
@testable import direct_lab

/// 가짜 메뉴바 앱·화면 잠자기. 실제 앱을 끄거나 켜지 않는다. (release-check 테스트)
@MainActor
final class FakeReleaseHost: ReleaseCheckHost {
    var running = false
    /// true이면 끄기 요청을 무시한다(안 꺼지는 앱).
    var ignoresQuit = false
    private(set) var quitCount = 0
    private(set) var launchCount = 0
    private(set) var wakeLockHeld = false
    var wakeLockFailure: String?

    func isAppRunning() -> Bool { running }

    func quitApp() {
        quitCount += 1
        if !ignoresQuit { running = false }
    }

    func relaunchApp(completion: @escaping @MainActor (String?) -> Void) {
        launchCount += 1
        running = true
        completion(nil)
    }

    func acquireWakeLock() -> String? {
        if let wakeLockFailure { return wakeLockFailure }
        wakeLockHeld = true
        return nil
    }

    func releaseWakeLock() { wakeLockHeld = false }
}

@MainActor
final class FakeReleaseOutput: ReleaseCheckOutput {
    private(set) var samples: [ReleaseSampleRow] = []
    private(set) var summary: String?

    func write(sample: ReleaseSampleRow) throws { samples.append(sample) }
    func write(summary: String) throws { self.summary = summary }
}

/// release-check 세션과 가짜들. 시계는 4ms씩만 흐른다.
///
/// macOS 흉내: 슬라이더가 바뀌면(`set`·`setSmoothly`) macOS가 자기 값 level = top × 슬라이더, cap = top을 바로 다시 쓴다.
/// 프레임버퍼는 실제처럼 16.16 고정소수 눈금으로 저장한다(macOS가 보낸 값도, 도구가 쓴 값도).
@MainActor
final class ReleaseRig {
    /// 실제 기기에서 슬라이더 1.0의 값. 600이 아니라 39321596 / 65536이었다(첫 실행 20261130-020138).
    static let measuredTop: Double = 39_321_596.0 / 65536

    let framebuffer: FakeFramebuffer
    let slider: FakeSlider
    let caps: FakeCapReader
    let host = FakeReleaseHost()
    let events = FakeSink()
    let output = FakeReleaseOutput()
    let clock = FakeClock()
    var scaleValue: Double? = 65946
    private(set) var exits: [Int32] = []
    private(set) var said: [String] = []
    var session: ReleaseCheckSession!

    init(rounds: Int = 1, slider start: Float = 1, displayBrightnessCap: Double = 1600, appRunning: Bool = false, macOSTop top: Double = 600) {
        let grid = FakeFramebuffer.fixedPoint
        let framebuffer = FakeFramebuffer(level: grid(top * Double(start)), cap: grid(top))
        framebuffer.storesFixedPoint = true
        self.framebuffer = framebuffer
        slider = FakeSlider(start)
        caps = FakeCapReader(displayBrightnessCap)
        host.running = appRunning
        let macOS: (Float) -> Void = { value in
            framebuffer.level = grid(top * Double(value))
            framebuffer.cap = grid(top)
        }
        slider.onSet = macOS
        slider.onSmoothSet = macOS
        let clock = clock
        session = ReleaseCheckSession(
            options: ReleaseCheckOptions(rounds: rounds),
            startup: ReleaseStartup(level: framebuffer.level, cap: framebuffer.cap, slider: start, displayBrightnessCap: displayBrightnessCap),
            framebuffer: framebuffer, slider: slider, scale: { [unowned self] in scaleValue },
            capReader: caps, host: host, events: events, output: output,
            now: { clock.seconds }, date: { Date(timeIntervalSince1970: 0) },
            say: { [unowned self] in said.append($0) }, sayError: { [unowned self] in said.append($0) },
            onExit: { [unowned self] in exits.append($0) }
        )
    }

    func start() {
        session.start(pid: 1, folderPath: "/tmp/release-check-test")
    }

    /// 시계를 4ms씩 흘리며 tick을 부른다.
    func advance(_ seconds: TimeInterval) {
        let steps = Int((seconds / ReleaseCheckPlan.fastSampleSeconds).rounded())
        for _ in 0..<steps where !session.isFinished {
            clock.seconds += ReleaseCheckPlan.fastSampleSeconds
            session.tick()
        }
    }

    /// 조건이 참이 되거나 끝날 때까지(최대 `limit`초) 흘린다. 조건이 참이 됐으면 true
    @discardableResult
    func run(until condition: () -> Bool, limit: TimeInterval = 200) -> Bool {
        var elapsed: TimeInterval = 0
        while !condition(), !session.isFinished, elapsed < limit {
            clock.seconds += ReleaseCheckPlan.fastSampleSeconds
            elapsed += ReleaseCheckPlan.fastSampleSeconds
            session.tick()
        }
        return condition()
    }

    /// 끝날 때까지 흘린다.
    func runToEnd() {
        run(until: { session.isFinished })
    }

    /// events.csv의 단계 줄(`phase=…`)에서 단계 이름만
    var phases: [String] {
        events.rows.filter { $0.event == .note && $0.detail.hasPrefix("phase=") }
            .map { String($0.detail.dropFirst("phase=".count).prefix { $0 != " " }) }
    }

    func count(_ event: DirectEvent) -> Int { events.rows.filter { $0.event == event }.count }

    var writes: [String] {
        framebuffer.writes.map { "\(DirectEventRow.keyName($0.key)) \($0.nits)" }
    }
}
