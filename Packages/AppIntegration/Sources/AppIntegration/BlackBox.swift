import BoostEngines
import Foundation
import SystemBridge

/// 블랙박스 줄을 받는 곳. 실제는 통합 로그(`LogBlackBoxSink`), 테스트는 줄을 모으는 가짜로 바꾼다.
/// 테스트가 `os_log`를 읽지 않아도 되게 하려고 둔 경계다.
@MainActor
protocol BlackBoxLogSink: AnyObject {
    /// `BlackBox` 범주의 줄
    func blackBox(_ line: String)
    /// `Context` 범주의 줄(Space·앞 앱 바뀜)
    func context(_ line: String)
}

/// 통합 로그에 `notice`로 쓴다. 값은 밝기·번들 ID뿐이라 `privacy: .public`이다.
@MainActor
final class LogBlackBoxSink: BlackBoxLogSink {
    func blackBox(_ line: String) { AppLog.blackBox.notice("\(line, privacy: .public)") }
    func context(_ line: String) { AppLog.context.notice("\(line, privacy: .public)") }
}

/// 엔진 문제 사건의 앞뒤 값을 남기는 블랙박스. (#77, Refs #70)
///
/// ## 하는 일
/// - 부스트 중에만 `SnapshotSource`(실제는 `PeriodicSnapshotSource`)를 따로 돌려 최근 10초치 스냅숏을 들고 있는다(고리 버퍼).
///   엔진의 스냅숏을 엿보지 않는다. 읽기만 하고 프레임버퍼·슬라이더에 쓰지 않는다.
/// - 엔진 사건 중 기록을 부르는 것(`isTrigger`)이 나면 덩어리 하나를 연다:
///   머리 줄 → 앞 구간(들고 있던 것 전부) → 뒤 구간(들어오는 대로) → 끝 줄.
/// - 뒤 구간 안에 또 부르는 사건이 나면 같은 덩어리에 사건 줄을 넣고 뒤 구간을 그 사건에서 10초로 늘린다.
/// - 부스트가 이미 끝나 읽기가 멈춰 있을 때 덩어리가 열리면(주로 reset 뒤의 `resetUnverified`) 뒤 구간 10초 동안만 다시 읽는다.
///   앞 구간은 부스트가 끝날 때까지 읽은 것이라, 앞 구간 끝과 사건 사이의 틈이 상대 시각에 보인다. 덩어리가 끝나면 부스트가 아니니 멈춘다.
/// - 앱이 끝날 때 열린 덩어리가 있으면 끝 줄을 쓰고 읽기를 멈춘다.
///
/// ## 하지 않는 일
/// 상태 머신과 컨트롤러 동작에 끼어들지 않는다. 컨트롤러가 알려 주는 것(부스트 여부, 엔진 사건, 종료)만 받는다.
@MainActor
public final class BlackBoxRecorder {
    /// 앞 구간과 뒤 구간의 길이 (Q5). 엔진 상수를 가져다 쓰지 않는다.
    static let window: Duration = .seconds(10)

    private let scheduler: any AppScheduler
    private let sink: any BlackBoxLogSink
    private let makeSource: @MainActor () -> any SnapshotSource

    private var source: (any SnapshotSource)?
    private var isBoosting = false
    private var isTerminated = false
    /// 오래된 것이 앞. `takenAt`이 마지막 스냅숏보다 10초 넘게 앞서면 버린다.
    private var ring: [DisplaySnapshot] = []
    private var chunk: Chunk?
    private var chunkCount = 0

    private struct Chunk {
        let number: Int
        /// 첫 사건의 시각. 줄의 상대 시각은 이 시각 기준이다.
        let origin: ContinuousClock.Instant
        var endsAt: ContinuousClock.Instant
        var eventCount = 1
        var backCount = 0
        var timer: (any ScheduledWork)?
    }

    enum CloseReason: String {
        case timeUp = "시간 다 됨"
        case appExit = "앱 종료"
    }

    /// - Parameter makeSource: 부스트가 시작될 때마다 읽기 소스를 하나 만든다. 부분 실패(프레임버퍼·슬라이더 없음)는 만드는 쪽이 로그를 남기고 값 없이 읽는다.
    init(scheduler: any AppScheduler, sink: any BlackBoxLogSink, makeSource: @escaping @MainActor () -> any SnapshotSource) {
        self.scheduler = scheduler
        self.sink = sink
        self.makeSource = makeSource
    }

    // MARK: - 컨트롤러가 알려 주는 것

    /// 부스트 여부. 같은 값이면 아무것도 하지 않는다. 부스트가 끝나도 열린 덩어리가 있으면 그 끝까지 읽는다 (Q1-3).
    /// 부스트가 끝난 뒤에 덩어리가 열리면 그 덩어리의 뒤 구간 동안 다시 읽고, 덩어리가 끝날 때 부스트가 아니면 멈춘다 (`openChunk`).
    func setBoosting(_ boosting: Bool) {
        guard !isTerminated, boosting != isBoosting else { return }
        isBoosting = boosting
        if boosting {
            startSource()
        } else if chunk == nil {
            stopSource()
        }
    }

    /// 엔진 사건. 기록을 부르는 사건이면 덩어리를 열거나 늘린다.
    func engineEvent(_ event: DirectEngineEvent) {
        guard !isTerminated, Self.isTrigger(event) else { return }
        let now = scheduler.now()
        if var open = chunk {
            open.eventCount += 1
            open.endsAt = now + Self.window
            chunk = open
            sink.blackBox("블랙박스 #\(open.number) \(Self.relative(now - open.origin)) 사건 \(String(describing: event))")
            scheduleEnd()
        } else {
            openChunk(for: event, at: now)
        }
    }

    /// Space·앞 앱 바뀜. `Context` 줄은 늘 쓰고, 덩어리가 열려 있으면 그 안에도 한 줄 넣는다 (Q6).
    func noteContext(_ event: ContextEvent) {
        sink.context("맥락 \(event.text)")
        guard !isTerminated, let open = chunk else { return }
        sink.blackBox("블랙박스 #\(open.number) \(Self.relative(scheduler.now() - open.origin)) \(event.text)")
    }

    /// 앱이 끝난다. 열린 덩어리는 끝 줄을 쓰고 읽기를 멈춘다. 이미 쓴 줄은 그대로다(앞 구간은 사건 때 썼다).
    func appWillTerminate() {
        guard !isTerminated else { return }
        isTerminated = true
        closeChunk(reason: .appExit)
        stopSource()
        ring = []
    }

    /// 기록을 부르는 엔진 사건 (Q4). `turnedOff`는 이유와 관계없이 부른다. `sliderBelowTop`도 밝기 키가 아니라
    /// 제어 센터 슬라이더나 macOS가 슬라이더를 움직였을 때 나므로 넣는다.
    static func isTrigger(_ event: DirectEngineEvent) -> Bool {
        switch event {
        case .overwritten, .resetUnverified: true
        case .turnedOff: true
        case .backedOffForHDR, .resumedAfterHDR, .osCapLimited, .reapplied, .autoBrightnessActive, .presetSwitched, .presetSwitchUnconfirmed, .hdrVisibilityChanged: false
        }
    }

    // MARK: - 읽기

    private func startSource() {
        guard source == nil else { return }
        let created = makeSource()
        source = created
        // 첫 틱은 `start` 안에서 바로 불린다. `source`를 먼저 잡아 둔다.
        created.start(mode: .boosting) { [weak self] snapshot in self?.received(snapshot) }
    }

    private func stopSource() {
        source?.stop()
        source = nil
    }

    private func received(_ snapshot: DisplaySnapshot) {
        guard !isTerminated else { return }
        ring.append(snapshot)
        pruneRing(before: snapshot.takenAt)
        guard var open = chunk, snapshot.takenAt <= open.endsAt else { return }
        open.backCount += 1
        chunk = open
        sink.blackBox(Self.line(for: snapshot, number: open.number, origin: open.origin))
    }

    private func pruneRing(before instant: ContinuousClock.Instant) {
        let limit = instant - Self.window
        if let firstKept = ring.firstIndex(where: { $0.takenAt >= limit }) {
            if firstKept > 0 { ring.removeFirst(firstKept) }
        } else {
            ring.removeAll()
        }
    }

    // MARK: - 덩어리

    private func openChunk(for event: DirectEngineEvent, at now: ContinuousClock.Instant) {
        pruneRing(before: now)
        chunkCount += 1
        let number = chunkCount
        let front = ring.filter { $0.takenAt <= now }
        sink.blackBox("블랙박스 #\(number) 사건 \(String(describing: event)) 앞 구간 \(front.count)개")
        for snapshot in front {
            sink.blackBox(Self.line(for: snapshot, number: number, origin: now))
        }
        chunk = Chunk(number: number, origin: now, endsAt: now + Self.window)
        scheduleEnd()
        // 부스트가 이미 끝나 읽기가 멈춰 있으면 뒤 구간 동안 다시 읽는다. 덩어리가 끝나면 `closeChunk`가 (부스트가 아니니) 멈춘다.
        // 첫 틱은 `start` 안에서 바로 불리므로 `chunk`를 먼저 잡아 두어 그 틱이 뒤 구간 첫 줄(+0.00초)로 들어가게 한다.
        startSource()
    }

    private func scheduleEnd() {
        chunk?.timer?.cancel()
        chunk?.timer = scheduler.schedule(after: Self.window) { [weak self] in self?.closeChunk(reason: .timeUp) }
    }

    private func closeChunk(reason: CloseReason) {
        guard let open = chunk else { return }
        open.timer?.cancel()
        chunk = nil
        sink.blackBox("블랙박스 #\(open.number) 끝: \(reason.rawValue), 사건 \(open.eventCount)개, 뒤 구간 \(open.backCount)개")
        if !isBoosting { stopSource() }
    }

    // MARK: - 줄 모양

    /// `블랙박스 #3 -1.25초 level=1200.0 cap=1200.0 screen=1.200 slider=1.000 hdr=0 dbc=1600(0.4초 전) cbd=1.200/1.200(0.4초 전) auto=0(0.4초 전)`
    /// 없는 값은 `-`. 1초 값(`dbc`, `cbd`, `auto`)은 읽은 지 몇 초 됐는지를 괄호에 넣는다. 한 줄은 대략 150자다.
    static func line(for snapshot: DisplaySnapshot, number: Int, origin: ContinuousClock.Instant) -> String {
        let taken = snapshot.takenAt
        func age(_ readAt: ContinuousClock.Instant) -> String { String(format: "(%.1f초 전)", seconds(taken - readAt)) }

        let dbc = snapshot.brightnessCap.map { String(format: "%.0f", $0.value) + age($0.readAt) } ?? "-"
        let cbd: String
        if snapshot.cbdHeadroom == nil, snapshot.cbdRequestedHeadroom == nil {
            cbd = "-/-"
        } else {
            let readAt = (snapshot.cbdHeadroom?.readAt ?? snapshot.cbdRequestedHeadroom?.readAt) ?? taken
            cbd = "\(number3(snapshot.cbdHeadroom?.value))/\(number3(snapshot.cbdRequestedHeadroom?.value))" + age(readAt)
        }
        let auto = snapshot.autoBrightness.map { ($0.value ? "1" : "0") + age($0.readAt) } ?? "-"
        let hdr = snapshot.hdrVisible.map { $0 ? "1" : "0" } ?? "-"

        return "블랙박스 #\(number) \(relative(taken - origin))"
            + " level=\(number1(snapshot.level)) cap=\(number1(snapshot.nitsCap))"
            + " screen=\(number3(snapshot.screenHeadroom)) slider=\(number3(snapshot.sliderPosition.map(Double.init)))"
            + " hdr=\(hdr) dbc=\(dbc) cbd=\(cbd) auto=\(auto)"
    }

    /// 사건 기준 상대 시각. 앞은 `-`, 뒤는 `+`, 소수 둘째 자리.
    static func relative(_ duration: Duration) -> String {
        String(format: "%+.2f초", seconds(duration))
    }

    private static func seconds(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds) + Double(attoseconds) / 1e18
    }

    private static func number1(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "-" }
    private static func number3(_ value: Double?) -> String { value.map { String(format: "%.3f", $0) } ?? "-" }
}
