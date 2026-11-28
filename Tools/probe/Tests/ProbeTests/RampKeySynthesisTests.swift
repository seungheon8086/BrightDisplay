import AppKit
import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import probe

@Suite("ramp-suite 키 사건 합성")
struct RampKeySynthesisTests {
    @Test("data1은 brightness-keys.md §5.2의 값과 같다")
    func knownValues() {
        #expect(RampKeySynthesis.data1(key: .up, state: .down, isRepeat: false) == 0x20a00)
        #expect(RampKeySynthesis.data1(key: .up, state: .down, isRepeat: true) == 0x20a01)
        #expect(RampKeySynthesis.data1(key: .up, state: .up, isRepeat: false) == 0x20b00)
        #expect(RampKeySynthesis.data1(key: .down, state: .down, isRepeat: false) == 0x30a00)
        #expect(RampKeySynthesis.data1(key: .down, state: .up, isRepeat: false) == 0x30b00)
    }

    @Test("decoder로 왕복: 만든 값을 풀면 처음 값이 나온다", arguments: [RampKey.up, .down], [RampKeyState.down, .up])
    func roundTrip(key: RampKey, state: RampKeyState) {
        for isRepeat in [false, true] {
            let data1 = RampKeySynthesis.data1(key: key, state: state, isRepeat: isRepeat)
            let flags = UInt64(RampKeySynthesis.modifierFlags(state: state))
            let decoded = RampKeyDecoder.decode(subtype: RampKeyDecoder.auxControlSubtype, data1: data1, eventFlags: flags)
            // 0xA00·0xB00은 Option·Shift 비트가 아니므로 수식키 표시는 비어 있어야 한다.
            #expect(decoded == RampKeyEvent(key: key, state: state, isRepeat: isRepeat, modifiers: RampKeyModifiers()))
        }
    }

    @Test("modifierFlags: 눌림 0xA00, 뗌 0xB00")
    func flags() {
        #expect(RampKeySynthesis.modifierFlags(state: .down) == 0xA00)
        #expect(RampKeySynthesis.modifierFlags(state: .up) == 0xB00)
    }

    @Test("합성한 CGEvent를 NSEvent로 되풀어도 같다 (이벤트는 보내지 않는다)")
    func cgEventRoundTrip() throws {
        let event = try #require(RampKeySynthesis.makeCGEvent(key: .down, state: .down, isRepeat: true))
        let ns = try #require(NSEvent(cgEvent: event))
        #expect(ns.type == .systemDefined)
        #expect(Int(ns.subtype.rawValue) == RampKeyDecoder.auxControlSubtype)
        #expect(ns.data1 == 0x30a01)
    }
}

/// 보낸 사건을 모으는 가짜 보내기. 보낼 때 `stopAfter`번째 사건이면 멈춤을 요청한다.
private final class FakePoster: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var posted: [RampScriptEvent] = []
    private let stopFlag = Atomic<Bool>(false)
    private let stopAfter: Int?

    init(stopAfter: Int? = nil) { self.stopAfter = stopAfter }

    var stopRequested: Bool { stopFlag.load(ordering: .relaxed) }

    func post(_ event: RampScriptEvent) -> Bool {
        lock.withLock {
            posted.append(event)
            if let stopAfter, posted.count == stopAfter { stopFlag.store(true, ordering: .relaxed) }
        }
        return true
    }
}

@Suite("ramp-suite 키 보내기")
struct RampKeySenderTests {
    private func events(_ actions: [RampScriptAction], pauseMs: Double = 5) -> [RampScriptEvent] {
        RampScript.expand(actions, pauseMs: pauseMs)
    }

    @Test("펼친 순서대로 모두 보내고, 보낸 시각은 순서대로다")
    func sendsAll() {
        let poster = FakePoster()
        let list = events([.single(.up), .single(.down)])
        let sender = RampKeySender(
            events: list, startNs: MachClock.nowNanoseconds() + 10_000_000,
            stopRequested: { poster.stopRequested }, post: { poster.post($0) }
        )
        sender.start()
        let outcome = sender.finish()
        #expect(outcome.sent.map(\.event) == list)
        #expect(outcome.stoppedEarly == false)
        #expect(outcome.failedCount == 0)
        #expect(outcome.sent.map(\.ns) == outcome.sent.map(\.ns).sorted())
        // 첫 사건은 시작 시각 이후에 나간다.
        #expect(outcome.sent[0].ns >= MachClock.nowNanoseconds() - 2_000_000_000)
    }

    @Test("누르고 있다가 멈추면 뗌을 보내고 끝낸다")
    func releasesHeldKeyOnStop() {
        let poster = FakePoster(stopAfter: 3) // 눌림, 반복, 반복 다음에 멈춤 요청
        let list = events([.hold(.up, repeats: 6), .single(.down)])
        let sender = RampKeySender(
            events: list, startNs: MachClock.nowNanoseconds() + 5_000_000,
            stopRequested: { poster.stopRequested }, post: { poster.post($0) }
        )
        sender.start()
        let outcome = sender.finish()
        #expect(outcome.stoppedEarly)
        let last = outcome.sent.last?.event
        #expect(last?.state == .up)
        #expect(last?.key == .up)
        #expect(last?.isRepeat == false)
        #expect(last?.label == "hold")
        // 눌림 1 + 반복 2 + 뗌 1. 뒤의 동작(내림)은 보내지 않았다.
        #expect(outcome.sent.count == 4)
        #expect(!outcome.sent.contains { $0.event.key == .down })
    }

    @Test("눌린 키가 없을 때 멈추면 뗌을 더 보내지 않는다")
    func noReleaseWhenNothingHeld() {
        let poster = FakePoster(stopAfter: 2) // 한 번 누름의 눌림·뗌 뒤에 멈춤
        let list = events([.single(.up), .single(.down)], pauseMs: 50)
        let sender = RampKeySender(
            events: list, startNs: MachClock.nowNanoseconds() + 5_000_000,
            stopRequested: { poster.stopRequested }, post: { poster.post($0) }
        )
        sender.start()
        let outcome = sender.finish()
        #expect(outcome.stoppedEarly)
        #expect(outcome.sent.count == 2)
    }

    @Test("사건을 못 만들면 보내지 못한 수로 센다")
    func failedPosts() {
        let list = events([.single(.up)])
        let sender = RampKeySender(
            events: list, startNs: MachClock.nowNanoseconds(), stopRequested: { false }, post: { _ in false }
        )
        sender.start()
        let outcome = sender.finish()
        #expect(outcome.sent.isEmpty)
        #expect(outcome.failedCount == 2)
    }
}
