import CoreGraphics
@testable import BoostEngines
@testable import SystemBridge

/// 가짜 D 시스템. 시계와 예약을 손으로 움직이고, 스냅숏은 테스트가 넣는다. (R5)
@MainActor
final class FakeDirectSystem: DirectSystem {
    var model: String? = "MacBookPro18,1"
    var display: CGDirectDisplayID? = 1
    let framebuffer = FakeFramebuffer(level: 600, cap: 600)
    let slider = FakeSlider(1)
    var framebufferError: FramebufferError?
    var sliderError: SliderError?
    let cbd = FakeStatusReader()
    var coreBrightness: any CoreBrightnessStatusReading { cbd }
    let source = FakeSnapshotSource()
    /// 프리셋 읽기·바꾸기 가짜(#104). `makePresetAccess`가 돌려준다.
    let presets = FakePresetAccess()
    /// nil이 아니면 `makePresetAccess`가 이 오류로 던진다(함수를 못 찾음).
    var presetAccessError: DisplayPresetError?

    private(set) var clock = ContinuousClock.now
    private var queue: [Work] = []
    private var sequence = 0

    func modelIdentifier() -> String? { model }
    func builtInDisplay() -> CGDirectDisplayID? { display }
    func makeFramebuffer() throws(FramebufferError) -> any FramebufferAccess {
        if let framebufferError { throw framebufferError }
        return framebuffer
    }
    func makeSlider(display: CGDirectDisplayID) throws(SliderError) -> any SliderAccess {
        if let sliderError { throw sliderError }
        return slider
    }
    func makeSnapshotSource(framebuffer: any FramebufferAccess, slider: any SliderAccess) -> any SnapshotSource { source }
    func makePresetAccess(display: CGDirectDisplayID) throws(DisplayPresetError) -> any DisplayPresetAccess {
        if let presetAccessError { throw presetAccessError }
        presets.system = self
        return presets
    }
    func now() -> ContinuousClock.Instant { clock }

    func schedule(after delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
        sequence += 1
        let item = Work(at: clock + delay, order: sequence, action: work)
        queue.append(item)
        return item
    }

    /// 시계를 앞으로 움직이며 때가 된 예약을 순서대로 부른다.
    func advance(_ duration: Duration) {
        let end = clock + duration
        while let next = queue.filter({ !$0.cancelled && $0.at <= end }).min(by: { ($0.at, $0.order) < ($1.at, $1.order) }) {
            queue.removeAll { $0 === next }
            clock = max(clock, next.at)
            next.action()
        }
        queue.removeAll { $0.cancelled }
        clock = end
    }

    var pendingWork: Int { queue.filter { !$0.cancelled }.count }

    final class Work: ScheduledWork {
        let at: ContinuousClock.Instant
        let order: Int
        let action: @MainActor () -> Void
        var cancelled = false
        init(at: ContinuousClock.Instant, order: Int, action: @escaping @MainActor () -> Void) {
            self.at = at
            self.order = order
            self.action = action
        }
        func cancel() { cancelled = true }
    }
}

@MainActor
final class FakeStatusReader: CoreBrightnessStatusReading {
    var result: Result<CoreBrightnessStatus, DisplayBrightnessCapError> = .success(
        CoreBrightnessStatus(displayBrightnessCap: 1600, headroom: 1.2, requestedHeadroom: 1.2, autoBrightnessEnabled: false)
    )
    func read(completion: @escaping @MainActor (Result<CoreBrightnessStatus, DisplayBrightnessCapError>) -> Void) {
        completion(result)
    }
}

@MainActor
final class FakeSnapshotSource: SnapshotSource {
    private(set) var handler: (@MainActor (DisplaySnapshot) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0
    var isRunning: Bool { handler != nil }
    /// `start` 안에서 부른다. 실제 `PeriodicSnapshotSource`처럼 첫 틱을 바로 넘기는 경우를 흉내 낸다.
    var onStart: (@MainActor () -> Void)?

    func start(mode: SnapshotMode, onSnapshot: @escaping @MainActor (DisplaySnapshot) -> Void) {
        startCount += 1
        handler = onSnapshot
        onStart?()
    }
    func stop() {
        stopCount += 1
        handler = nil
    }
    func deliver(_ snapshot: DisplaySnapshot) { handler?(snapshot) }
}

/// 호출 순서를 한 줄로 남기는 기록. 저장소와 프리셋 접근이 함께 써서 "save가 select보다 먼저인가"를 본다.
@MainActor
final class PresetCallLog {
    private(set) var lines: [String] = []
    func add(_ line: String) { lines.append(line) }
    func index(of line: String) -> Int? { lines.firstIndex(of: line) }
}

/// 가짜 프리셋 저장소
@MainActor
final class FakePresetStore: PresetRestoreStore {
    private(set) var savedPresetID: DisplayPresetID?
    /// 지금까지 `save`에 넘긴 값(nil은 지움)
    private(set) var saves: [DisplayPresetID?] = []
    var log: PresetCallLog?

    init(saved: DisplayPresetID? = nil) {
        savedPresetID = saved
    }

    func save(_ id: DisplayPresetID?) {
        saves.append(id)
        savedPresetID = id
        log?.add("save(\(FakePresetAccess.name(id)))")
    }
}

/// 가짜 프리셋 접근. `select` 뒤 `flipDelay`가 지나면 지금 프리셋이 바뀐다(`nil`이면 안 바뀐다: 확인 실패를 흉내).
@MainActor
final class FakePresetAccess: DisplayPresetAccess {
    nonisolated static let xdr = DisplayPresetID(hex: "58627742a50b43f0bfbab725628fcbc7")!
    nonisolated static let sdr = DisplayPresetID(hex: "b090775a2e2444dbb1eee57bfcb0b57a")!
    nonisolated static let adobe = DisplayPresetID(hex: "11111111111111111111111111111111")!

    nonisolated static func name(_ id: DisplayPresetID?) -> String {
        switch id {
        case xdr: "xdr"
        case sdr: "sdr"
        case adobe: "other"
        case nil: "nil"
        default: id!.description
        }
    }

    /// 유효한 프리셋 목록. 기본은 XDR, SDR, Adobe 셋이다.
    var list: [DisplayPreset] = [
        DisplayPreset(index: 0, id: xdr, name: "Apple XDR Display (P3-1600 nits)"),
        DisplayPreset(index: 1, id: sdr, name: "Apple Display (P3-500 nits)"),
        DisplayPreset(index: 2, id: adobe, name: "Adobe RGB"),
    ]
    /// 지금 프리셋. 기본은 XDR이다.
    var active: DisplayPresetID? = xdr
    var presetsFail = false
    var activeFails = false
    /// `select`가 던질 오류. nil이면 던지지 않는다.
    var selectError: DisplayPresetError?
    var selectResult = true
    /// `select` 뒤 이 시간이 지나면 `active`가 바뀐다. nil이면 바뀌지 않는다.
    var flipDelay: Duration? = .milliseconds(200)
    /// 앞으로 이 수만큼의 `select`는 true를 돌려주지만 바뀌지 않는다(확인 실패를 한두 번만 흉내 낼 때)
    var ignoredSelects = 0
    /// 이 ID로 가는 `select`는 true를 돌려주지만 바뀌지 않는다
    var neverFlipsTo: Set<DisplayPresetID> = []
    /// `select` 호출 기록
    private(set) var selects: [DisplayPresetID] = []
    var log: PresetCallLog?
    /// `active`가 실제로 바뀐 직후 부른다. "macOS가 레벨·cap을 다시 씀"을 흉내 낸다.
    var onFlip: ((DisplayPresetID) -> Void)?
    /// 가짜 시계에 예약하려고 `FakeDirectSystem.makePresetAccess`가 채운다.
    weak var system: FakeDirectSystem?

    func presets() throws(DisplayPresetError) -> [DisplayPreset] {
        if presetsFail { throw .frameworkUnavailable("가짜") }
        return list
    }

    func activePresetID() throws(DisplayPresetError) -> DisplayPresetID? {
        if activeFails { throw .frameworkUnavailable("가짜") }
        return active
    }

    @discardableResult
    func select(_ id: DisplayPresetID) throws(DisplayPresetError) -> Bool {
        selects.append(id)
        log?.add("select(\(Self.name(id)))")
        if let selectError { throw selectError }
        guard selectResult else { return false }
        if ignoredSelects > 0 {
            ignoredSelects -= 1
            return true
        }
        if neverFlipsTo.contains(id) { return true }
        if let flipDelay, let system {
            _ = system.schedule(after: flipDelay) { [weak self] in
                guard let self else { return }
                active = id
                onFlip?(id)
            }
        }
        return true
    }
}
