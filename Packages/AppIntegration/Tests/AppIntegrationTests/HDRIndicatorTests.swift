import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge
import Testing
@testable import AppIntegration

/// 값을 손으로 정하는 가짜 화면 밝기 여유값. 읽은 횟수를 센다.
@MainActor
final class ScriptedHeadroom: ScreenHeadroomReading {
    var value: Double?
    private(set) var readCount = 0

    init(_ value: Double? = 1.2) {
        self.value = value
    }

    func currentHeadroom() -> Double? {
        readCount += 1
        return value
    }
}

/// HDR 표시 범위 (FR-6, NFR-6, #84): 질문지 Q5의 18–24
@Suite("HDR 표시 범위")
@MainActor
struct HDRIndicatorTests {
    private func harness(_ scope: HDRIndicatorScope, headroom: Double? = 1.2) -> (Harness, ScriptedHeadroom) {
        let reader = ScriptedHeadroom(headroom)
        let h = Harness(stored: AppSettings(hdrIndicator: scope), screenHeadroom: reader)
        return (h, reader)
    }

    // MARK: 18, 19

    @Test("18. whileBoosting: 대기 중 headroom 읽기 0번, 예약 없음")
    func whileBoostingNeverReads() async {
        let (h, reader) = harness(.whileBoosting, headroom: 2.0)
        await h.start()
        h.advance(.seconds(5))
        #expect(reader.readCount == 0)
        #expect(h.scheduler.pendingCount == 0)
        #expect(!h.controller.hdrVisibleOutsideBoost)
        #expect(h.controller.settings.hdrIndicator == .whileBoosting)
    }

    @Test("19. always + 대기: 시작 때 한 번 + 0.5초마다 읽는다")
    func alwaysReadsEveryHalfSecond() async {
        let (h, reader) = harness(.always)
        await h.start()
        #expect(reader.readCount == 1)  // 시작하자마자 한 번
        h.advance(.milliseconds(499))
        #expect(reader.readCount == 1)
        h.advance(.milliseconds(1))
        #expect(reader.readCount == 2)
        h.advance(.seconds(2))
        #expect(reader.readCount == 6)
    }

    @Test("19-b. always + 대기: 2.0 → 보임, 1.2 → 안 보임, nil → 안 보임. 엔진 상태는 그대로")
    func alwaysFollowsHeadroom() async {
        let (h, reader) = harness(.always, headroom: 2.0)
        await h.start()
        #expect(h.controller.hdrVisibleOutsideBoost)  // 시작 때 읽은 값
        #expect(h.controller.engineStatus == .ready)  // 부스트 밖 HDR은 엔진 상태를 바꾸지 않는다

        reader.value = 1.2
        h.advance(.milliseconds(500))
        #expect(!h.controller.hdrVisibleOutsideBoost)

        reader.value = 2.0
        h.advance(.milliseconds(500))
        #expect(h.controller.hdrVisibleOutsideBoost)

        reader.value = nil
        h.advance(.milliseconds(500))
        #expect(!h.controller.hdrVisibleOutsideBoost)
    }

    @Test("19-c. 문턱은 1.5이고 \"넘어야\" 보인다")
    func thresholdIsExclusive() async {
        let (h, reader) = harness(.always, headroom: 1.5)
        await h.start()
        #expect(!h.controller.hdrVisibleOutsideBoost)
        reader.value = 1.51
        h.advance(.milliseconds(500))
        #expect(h.controller.hdrVisibleOutsideBoost)
    }

    // MARK: 20

    @Test("20. always + 부스트 들어감 → 읽기 멈춤, 값 false. 부스트 끝 → 바로 한 번 읽고 이어서 읽는다")
    func stopsWhileBoosting() async {
        let (h, reader) = harness(.always, headroom: 2.0)
        await h.start()
        #expect(h.controller.hdrVisibleOutsideBoost)

        h.boost(to: 1.5)
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
        #expect(!h.controller.hdrVisibleOutsideBoost)
        let frozen = reader.readCount
        h.advance(.seconds(5))
        #expect(reader.readCount == frozen)

        h.controller.menuSliderMoved(to: 0.5)  // 부스트를 끝낸다
        #expect(h.controller.state.position < 1.0)
        #expect(reader.readCount == frozen + 1)  // 바로 한 번
        #expect(h.controller.hdrVisibleOutsideBoost)
        h.advance(.seconds(1))
        #expect(reader.readCount == frozen + 3)
    }

    @Test("20-b. 부스트 중 HDR 때문에 물러난 동안에도 부스트 밖 읽기는 하지 않는다")
    func doesNotReadWhileYielded() async {
        let (h, reader) = harness(.always)
        await h.start()
        h.boost(to: 1.5)
        let frozen = reader.readCount
        h.engineEvent(.backedOffForHDR)
        #expect(h.controller.engineStatus == .yieldedToHDR)
        h.advance(.seconds(3))
        #expect(reader.readCount == frozen)
    }

    // MARK: 21

    @Test("21. always + 잠금·잠자기 → 멈춤. 모든 이유가 풀리면 바로 다시 읽는다")
    func stopsWhileLockedOrAsleep() async {
        let (h, reader) = harness(.always, headroom: 2.0)
        await h.start()
        #expect(h.controller.hdrVisibleOutsideBoost)

        h.controller.handle(.screenLocked)
        h.controller.handle(.screensDidSleep)
        #expect(!h.controller.hdrVisibleOutsideBoost)
        let frozen = reader.readCount
        h.advance(.seconds(3))
        #expect(reader.readCount == frozen)

        h.controller.handle(.screenUnlocked)  // 화면 잠자기가 아직 걸려 있다
        h.advance(.seconds(3))
        #expect(reader.readCount == frozen)
        #expect(!h.controller.hdrVisibleOutsideBoost)

        h.controller.handle(.screensDidWake)  // 모든 이유가 풀렸다
        await h.settle()
        #expect(reader.readCount == frozen + 1)
        #expect(h.controller.hdrVisibleOutsideBoost)
        h.advance(.milliseconds(500))
        #expect(reader.readCount == frozen + 2)
    }

    @Test("21-b. 시스템 잠자기도 같다")
    func stopsWhileSystemSleeps() async {
        let (h, reader) = harness(.always)
        await h.start()
        h.controller.handle(.willSleep)
        let frozen = reader.readCount
        h.advance(.seconds(3))
        #expect(reader.readCount == frozen)
        h.controller.handle(.didWake)
        await h.settle()
        #expect(reader.readCount == frozen + 1)
    }

    // MARK: 22

    @Test("22. always → whileBoosting: 바로 멈추고 값 false, 한 번 저장, 엔진 reset·probe가 늘지 않는다")
    func switchingToWhileBoostingStopsAtOnce() async {
        let (h, reader) = harness(.always, headroom: 2.0)
        await h.start()
        #expect(h.controller.hdrVisibleOutsideBoost)
        let engines = h.bin.engines.count
        let probes = h.engine.count(.probe)
        let resets = h.engine.count(.reset)
        let saved = h.store.saved.count
        let reads = reader.readCount

        h.controller.setHDRIndicator(.whileBoosting)
        #expect(h.controller.settings.hdrIndicator == .whileBoosting)
        #expect(!h.controller.hdrVisibleOutsideBoost)
        #expect(h.store.saved.count == saved + 1)
        #expect(h.store.saved.last?.hdrIndicator == .whileBoosting)
        h.advance(.seconds(3))
        #expect(reader.readCount == reads)
        #expect(h.scheduler.pendingCount == 0)
        #expect(h.bin.engines.count == engines)
        #expect(h.engine.count(.probe) == probes)
        #expect(h.engine.count(.reset) == resets)

        h.controller.setHDRIndicator(.whileBoosting)  // 같은 값
        #expect(h.store.saved.count == saved + 1)
    }

    @Test("22-b. whileBoosting → always: 바로 읽기 시작. 부스트 중이면 아직 읽지 않고, 엔진은 그대로")
    func switchingToAlwaysStartsAtOnce() async {
        let (h, reader) = harness(.whileBoosting, headroom: 2.0)
        await h.start()
        #expect(reader.readCount == 0)
        let engines = h.bin.engines.count
        let probes = h.engine.count(.probe)
        let resets = h.engine.count(.reset)

        h.controller.setHDRIndicator(.always)
        #expect(reader.readCount == 1)
        #expect(h.controller.hdrVisibleOutsideBoost)
        #expect(h.store.saved.last?.hdrIndicator == .always)
        #expect(h.bin.engines.count == engines)
        #expect(h.engine.count(.probe) == probes)
        #expect(h.engine.count(.reset) == resets)
    }

    @Test("22-c. 부스트 중에 always로 바꿔도 부스트는 그대로이고 읽지 않는다. 부스트가 끝나면 읽는다")
    func switchingToAlwaysWhileBoosting() async {
        let (h, reader) = harness(.whileBoosting, headroom: 2.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.setHDRIndicator(.always)
        h.advance(.seconds(2))
        #expect(reader.readCount == 0)
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))

        h.controller.menuSliderMoved(to: 0.5)
        #expect(reader.readCount == 1)
    }

    @Test("22-d. 다른 설정(N100)을 바꿔 엔진을 새로 만들어도 읽기는 이어진다")
    func keepsReadingAfterEngineRebuild() async {
        let (h, reader) = harness(.always, headroom: 2.0)
        await h.start()
        #expect(h.controller.setNativeMaxNits(600))
        await h.settle()
        #expect(h.controller.settings.hdrIndicator == .always)
        let before = reader.readCount
        h.advance(.seconds(1))
        #expect(reader.readCount == before + 2)
        #expect(h.controller.hdrVisibleOutsideBoost)
    }

    // MARK: 23

    @Test("23. 종료 시작 뒤 읽기 없음, 값 false. 종료 중 설정 바꾸기는 무시한다")
    func noReadsAfterShutdown() async {
        let (h, reader) = harness(.always, headroom: 2.0)
        await h.start()
        #expect(h.controller.hdrVisibleOutsideBoost)

        h.controller.shutDown {}
        #expect(!h.controller.hdrVisibleOutsideBoost)
        let frozen = reader.readCount
        h.advance(.seconds(5))
        #expect(reader.readCount == frozen)

        let saved = h.store.saved.count
        h.controller.setHDRIndicator(.whileBoosting)
        #expect(h.controller.settings.hdrIndicator == .always)
        #expect(h.store.saved.count == saved)
    }

    // MARK: 부품을 안 넘기면

    @Test("screenHeadroom을 넘기지 않으면(nil) always여도 읽지 않고 죽지 않는다")
    func noReaderNoWatch() async {
        let h = Harness(stored: AppSettings(hdrIndicator: .always))
        await h.start()
        h.advance(.seconds(3))
        #expect(!h.controller.hdrVisibleOutsideBoost)
        h.controller.setHDRIndicator(.whileBoosting)
        h.controller.shutDown {}
    }

    // MARK: 24

    @Test("24. hdrIndicator 키가 없음·\"sometimes\"·숫자·null·객체 → whileBoosting, 같은 파일의 다른 키는 그대로")
    func decodeFallsBackOnlyThatKey() throws {
        for json in [
            #"{"nativeMaxNits": 700, "startBrightness": "full"}"#,
            #"{"nativeMaxNits": 700, "startBrightness": "full", "hdrIndicator": "sometimes"}"#,
            #"{"nativeMaxNits": 700, "startBrightness": "full", "hdrIndicator": 1}"#,
            #"{"nativeMaxNits": 700, "startBrightness": "full", "hdrIndicator": null}"#,
            #"{"nativeMaxNits": 700, "startBrightness": "full", "hdrIndicator": {"a": 1}}"#,
        ] {
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            #expect(settings.hdrIndicator == .whileBoosting, "\(json)")
            #expect(settings.nativeMaxNitsOverride == 700, "\(json)")
            #expect(settings.startBrightness == .full, "\(json)")
        }
    }

    @Test("24-b. 두 값은 그대로 읽히고, 저장하면 키와 값이 문서와 같다")
    func decodeAndEncodeKnownValues() throws {
        for (text, expected) in [("whileBoosting", HDRIndicatorScope.whileBoosting), ("always", .always)] {
            let json = #"{"nativeMaxNits": 650, "hdrIndicator": "\#(text)"}"#
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            #expect(settings.hdrIndicator == expected)
            #expect(settings.nativeMaxNitsOverride == 650)
        }
        let data = try JSONEncoder().encode(AppSettings(hdrIndicator: .always))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["hdrIndicator"] as? String == "always")
        #expect(AppSettings().hdrIndicator == .whileBoosting)
        #expect(HDRIndicatorScope.allCases == [.whileBoosting, .always])
    }
}

/// `HDRWatcher` 단독 (가짜 시계와 가짜 headroom만)
@Suite("HDRWatcher")
@MainActor
struct HDRWatcherTests {
    private func make(_ value: Double? = 1.2) -> (HDRWatcher, ScriptedHeadroom, FakeScheduler) {
        let reader = ScriptedHeadroom(value)
        let scheduler = FakeScheduler()
        return (HDRWatcher(reader: reader, scheduler: scheduler), reader, scheduler)
    }

    @Test("같은 값이 이어지면 onChange는 한 번만 불린다")
    func notifiesOnlyOnChange() {
        let (watcher, reader, scheduler) = make(2.0)
        var seen: [Bool] = []
        watcher.start { seen.append($0) }
        scheduler.advance(.seconds(3))
        #expect(reader.readCount == 7)
        #expect(seen == [true])

        reader.value = 1.2
        scheduler.advance(.milliseconds(500))
        scheduler.advance(.seconds(2))
        #expect(seen == [true, false])
    }

    @Test("처음부터 안 보이면 onChange가 불리지 않는다. nil도 안 보임이다")
    func quietWhenNeverVisible() {
        let (watcher, reader, scheduler) = make(1.2)
        var seen: [Bool] = []
        watcher.start { seen.append($0) }
        reader.value = nil
        scheduler.advance(.seconds(2))
        #expect(seen.isEmpty)
        #expect(!watcher.isHDRVisible)
    }

    @Test("start를 또 불러도 무시한다. 바로 한 번 읽고 예약은 하나뿐이다")
    func startTwiceIsIgnored() {
        let (watcher, reader, scheduler) = make()
        watcher.start { _ in }
        watcher.start { _ in }
        #expect(reader.readCount == 1)
        #expect(scheduler.pendingCount == 1)
    }

    @Test("stop: 예약을 취소하고, 보이던 중이었으면 false로 알리고, 여러 번 불러도 안전하다")
    func stopCancelsAndNotifiesFalse() {
        let (watcher, reader, scheduler) = make(2.0)
        var seen: [Bool] = []
        watcher.start { seen.append($0) }
        watcher.stop()
        watcher.stop()
        #expect(seen == [true, false])
        #expect(!watcher.isRunning)
        #expect(!watcher.isHDRVisible)
        #expect(scheduler.pendingCount == 0)
        let frozen = reader.readCount
        scheduler.advance(.seconds(3))
        #expect(reader.readCount == frozen)
    }

    @Test("stop 전에 start하지 않아도 안전하다. 멈춘 뒤 다시 start하면 바로 읽는다")
    func stopBeforeStartAndRestart() {
        let (watcher, reader, _) = make(2.0)
        watcher.stop()
        #expect(reader.readCount == 0)
        var seen: [Bool] = []
        watcher.start { seen.append($0) }
        watcher.stop()
        watcher.start { seen.append($0) }
        #expect(reader.readCount == 2)
        #expect(seen == [true, false, true])
    }

    @Test("onChange 안에서 stop을 불러도 다시 예약하지 않는다")
    func stopInsideCallback() {
        let (watcher, _, scheduler) = make(2.0)
        watcher.start { [unowned watcher] _ in watcher.stop() }
        #expect(!watcher.isRunning)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("읽는 간격은 0.5초")
    func intervalIsHalfSecond() {
        #expect(HDRWatcher.interval == .milliseconds(500))
    }
}
