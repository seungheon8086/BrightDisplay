import CoreGraphics
import Foundation

/// `windows.csv` 한 줄. 줄은 창이 바뀔 때만 쓴다.
struct WindowLogRow: Equatable, Sendable {
    enum Kind: String, Sendable {
        /// 처음 봄
        case seen
        /// 틀·알파·레이어·onscreen 중 하나라도 바뀜
        case change
        /// 목록(또는 우리가 보는 조건)에서 없어짐. 값은 마지막으로 본 것.
        case gone
    }

    let tMs: Double
    let kind: Kind
    let entry: WindowEntry

    static let columns = ["t_ms", "event", "id", "owner", "pid", "layer", "x", "y", "w", "h", "alpha", "onscreen"]

    var csv: String {
        EventLog.csvLine([
            RecordFormat.ms(tMs), kind.rawValue, String(entry.id), entry.ownerName, String(entry.ownerPID), String(entry.layer),
            String(format: "%.2f", entry.frame.minX), String(format: "%.2f", entry.frame.minY),
            String(format: "%.2f", entry.frame.width), String(format: "%.2f", entry.frame.height),
            String(format: "%.3f", entry.alpha), entry.isOnscreen ? "1" : "0",
        ])
    }
}

/// 한 번 읽은 창 하나의 알파·onscreen. 요약이 나타남 구간과 알파를 셀 때 쓴다. `gone`이면 목록에서 없어진 표본이다.
struct WindowSample: Equatable, Sendable {
    let tMs: Double
    let id: UInt32
    let alpha: Double
    let isOnscreen: Bool
    let isGone: Bool

    var isVisible: Bool { !isGone && isOnscreen && alpha > 0 }
}

/// 창 목록을 읽을 때마다 `ingest`로 넣으면 "바뀔 때만" 줄을 만든다. 화면 없이 시험할 수 있게 읽기와 분리했다.
struct WindowLogger: Sendable {
    let region: CGRect
    let ownPID: Int32

    private var known: [UInt32: WindowEntry] = [:]
    private(set) var rows: [WindowLogRow] = []
    /// 읽은 시각(ms). 바뀌지 않은 표본도 센다(간격 요약용).
    private(set) var pollTimes: [Double] = []
    /// 후보 크기(`WindowPicking.candidateWidth/Height`)인 창의 표본 전부. 줄과 달리 바뀌지 않은 표본도 담는다.
    private(set) var samples: [WindowSample] = []

    init(region: CGRect, ownPID: Int32) {
        self.region = region
        self.ownPID = ownPID
    }

    /// 보는 창: 틀이 영역과 겹치고, 레이어 1 이상, 우리 프로세스가 아닌 창.
    static func isWatched(_ entry: WindowEntry, region: CGRect, ownPID: Int32) -> Bool {
        entry.ownerPID != ownPID && entry.layer >= WindowPicking.minimumLayer && entry.frame.intersects(region)
    }

    static func isCandidateSize(_ entry: WindowEntry) -> Bool {
        WindowPicking.candidateWidth.contains(entry.frame.width) && WindowPicking.candidateHeight.contains(entry.frame.height)
    }

    mutating func ingest(_ windows: [WindowEntry], tMs: Double) {
        pollTimes.append(tMs)
        let watched = windows.filter { Self.isWatched($0, region: region, ownPID: ownPID) }.sorted { $0.id < $1.id }
        var seenNow = Set<UInt32>()
        for entry in watched {
            seenNow.insert(entry.id)
            if let before = known[entry.id] {
                if before != entry { rows.append(WindowLogRow(tMs: tMs, kind: .change, entry: entry)) }
            } else {
                rows.append(WindowLogRow(tMs: tMs, kind: .seen, entry: entry))
            }
            known[entry.id] = entry
            if Self.isCandidateSize(entry) {
                samples.append(WindowSample(tMs: tMs, id: entry.id, alpha: entry.alpha, isOnscreen: entry.isOnscreen, isGone: false))
            }
        }
        for id in known.keys.sorted() where !seenNow.contains(id) {
            guard let last = known.removeValue(forKey: id) else { continue }
            rows.append(WindowLogRow(tMs: tMs, kind: .gone, entry: last))
            if Self.isCandidateSize(last) {
                samples.append(WindowSample(tMs: tMs, id: id, alpha: 0, isOnscreen: false, isGone: true))
            }
        }
    }
}

/// 창 목록을 8ms 간격으로 읽는다. 메인 액터가 아닌 큐의 `DispatchSourceTimer`로 돌려서 메인 스레드 지연이 간격에 섞이지 않는다.
/// 한 번 읽는 데 8ms보다 오래 걸리면 타이머는 밀린 만큼 건너뛴다. 실제 간격은 요약에 낸다.
final class WindowPoller: @unchecked Sendable {
    static let interval: DispatchTimeInterval = .milliseconds(8)

    private let queue = DispatchQueue(label: "osd-lab.record.windows", qos: .userInteractive)
    private let startNs: UInt64
    private var logger: WindowLogger
    private var timer: (any DispatchSourceTimer)?

    init(region: CGRect, ownPID: Int32, startNs: UInt64) {
        self.startNs = startNs
        logger = WindowLogger(region: region, ownPID: ownPID)
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.interval, leeway: .nanoseconds(0))
        timer.setEventHandler { [self] in poll() }
        self.timer = timer
        timer.resume()
    }

    /// 타이머를 멈추고 모은 기록을 돌려준다. 여러 번 불러도 안전하다.
    func stop() -> WindowLogger {
        queue.sync {
            timer?.cancel()
            timer = nil
            return logger
        }
    }

    /// 읽는 동안의 가운데 시각을 표본 시각으로 쓴다(창 서버가 답한 순간은 호출 시작과 끝 사이 어딘가다).
    private func poll() {
        let before = MachClock.nowNanoseconds()
        let list = ScreenTools.windowList()
        let after = MachClock.nowNanoseconds()
        let middle = before &+ (after &- before) / 2
        logger.ingest(list, tMs: MachClock.milliseconds(middle, since: startNs))
    }
}
