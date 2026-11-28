import AppKit
import CoreGraphics

// 밝기 키 사건 합성과 시각에 맞춰 보내기. `probe ramp-suite`만 쓴다. (#88)
// 합성하는 사건은 밝기 올림·내림 두 키뿐이다. 슬라이더·레지스트리에는 쓰지 않는다.

enum RampKeySynthesis {
    /// `data1`: 위 16비트 = 키 종류(2 올림, 3 내림), 아래 16비트의 위 8비트 = 0x0A 눌림 / 0x0B 뗌, 맨 아래 비트 = 반복.
    /// `RampKeyDecoder`가 푸는 형식 그대로다(`brightness-keys.md` §2).
    static func data1(key: RampKey, state: RampKeyState, isRepeat: Bool) -> Int {
        let keyType = key == .up ? RampKeyDecoder.brightnessUp : RampKeyDecoder.brightnessDown
        let stateByte = state == .down ? 0x0A : 0x0B
        return (keyType << 16) | (stateByte << 8) | (isRepeat ? 1 : 0)
    }

    /// 보조키 합성에서 쓰는 관례: 눌림 0xA00, 뗌 0xB00.
    static func modifierFlags(state: RampKeyState) -> UInt {
        state == .down ? 0xA00 : 0xB00
    }

    /// 시스템 정의 사건(하위 종류 8). 못 만들면 nil.
    static func makeCGEvent(key: RampKey, state: RampKeyState, isRepeat: Bool) -> CGEvent? {
        NSEvent.otherEvent(
            with: .systemDefined, location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: modifierFlags(state: state)),
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
            subtype: Int16(RampKeyDecoder.auxControlSubtype),
            data1: data1(key: key, state: state, isRepeat: isRepeat), data2: -1
        )?.cgEvent
    }

    /// HID 위치로 보낸다. 손쉬운 사용 권한이 필요하다. 사건을 못 만들었으면 false.
    static func post(_ event: RampScriptEvent) -> Bool {
        guard let cgEvent = makeCGEvent(key: event.key, state: event.state, isRepeat: event.isRepeat) else { return false }
        cgEvent.post(tap: .cghidEventTap)
        return true
    }
}

/// 보낸 사건 하나. `ns`는 `MachClock` 값.
struct RampSentEvent: Equatable, Sendable {
    let ns: UInt64
    let event: RampScriptEvent
}

enum RampScriptCSV {
    static let header = csvLine(["t_ms", "wall", "key", "state", "repeat", "label"])

    static func line(_ sent: RampSentEvent, clock: RampClock) -> String {
        csvLine([
            clock.tMsText(sent.ns), clock.wallText(sent.ns),
            sent.event.key.rawValue, sent.event.state.rawValue, sent.event.isRepeat ? "true" : "false", sent.event.label,
        ])
    }
}

/// 펼친 사건 목록을 전용 스레드에서 시각에 맞춰 보낸다. 몇 ms 어긋날 수 있다.
/// 멈춤을 요청받으면 누르고 있던 키의 뗌을 보내고 끝낸다(뗌의 이름은 눌렀던 동작의 이름이다).
final class RampKeySender: @unchecked Sendable {
    struct Outcome: Equatable, Sendable {
        var sent: [RampSentEvent]
        /// 사건을 못 만들어 보내지 못한 수.
        var failedCount: Int
        var stoppedEarly: Bool
    }

    private let events: [RampScriptEvent]
    private let startNs: UInt64
    private let stopRequested: @Sendable () -> Bool
    private let post: @Sendable (RampScriptEvent) -> Bool
    private let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var outcome = Outcome(sent: [], failedCount: 0, stoppedEarly: false)
    private var finished = false

    /// `startNs`는 스크립트 시작의 `MachClock` 값(`offsetMs`의 0). `post`는 시험에서 바꿔 끼운다.
    init(
        events: [RampScriptEvent], startNs: UInt64, stopRequested: @escaping @Sendable () -> Bool,
        post: @escaping @Sendable (RampScriptEvent) -> Bool = RampKeySynthesis.post
    ) {
        self.events = events
        self.startNs = startNs
        self.stopRequested = stopRequested
        self.post = post
    }

    func start() {
        let thread = Thread { [self] in run() }
        thread.name = "probe.ramp.keysender"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    var isFinished: Bool { lock.withLock { finished } }

    /// 끝날 때까지 기다려 결과를 돌려준다.
    func finish() -> Outcome {
        done.wait()
        done.signal()
        return lock.withLock { outcome }
    }

    private func run() {
        var held: RampScriptEvent?
        var stopped = false
        for event in events {
            let target = startNs &+ UInt64(max(event.offsetMs, 0) * 1_000_000)
            guard waitUntil(target) else {
                stopped = true
                break
            }
            send(event)
            if event.state == .down, !event.isRepeat { held = event }
            if event.state == .up { held = nil }
        }
        if stopped, let held {
            send(RampScriptEvent(offsetMs: held.offsetMs, key: held.key, state: .up, isRepeat: false, label: held.label))
        }
        lock.withLock {
            outcome.stoppedEarly = stopped
            finished = true
        }
        done.signal()
    }

    private func send(_ event: RampScriptEvent) {
        let now = MachClock.nowNanoseconds()
        let ok = post(event)
        lock.withLock {
            if ok { outcome.sent.append(RampSentEvent(ns: now, event: event)) } else { outcome.failedCount += 1 }
        }
    }

    /// `target`(MachClock ns)까지 기다린다. 20ms 이하로 끊어 자면서 멈춤 요청을 본다. 멈춤을 요청받으면 false.
    private func waitUntil(_ target: UInt64) -> Bool {
        while true {
            if stopRequested() { return false }
            let now = MachClock.nowNanoseconds()
            if now >= target { return true }
            Thread.sleep(forTimeInterval: min(Double(target - now) / 1e9, 0.02))
        }
    }
}
