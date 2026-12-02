import Foundation
import Testing
@testable import AppIntegration

/// Issue 테스트 8. 크래시 표식: 부스트 진입 때 쓰고 나갈 때 지우며, 있으면 시작 때 되돌린다.
@Suite("크래시 표식")
@MainActor
struct CrashMarkerTests {
    @Test("부스트에 들어갈 때 쓰고, 나갈 때 지운다. 바뀔 때만 쓴다")
    func writesOnlyOnChange() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.menuSliderMoved(to: 0.75)  // 일반 구간 안: 쓰지 않는다
        #expect(h.marker.writes.isEmpty)

        h.boost(to: 1.5)
        #expect(h.marker.writes == [true])
        h.controller.menuSliderMoved(to: 1.75)  // 부스트 안: 쓰지 않는다
        _ = h.press(.up)
        h.flush()
        #expect(h.marker.writes == [true])

        h.controller.menuSliderMoved(to: 0.5)
        #expect(h.marker.writes == [true, false])
        #expect(!h.marker.isSet)
    }

    @Test("긴급 해제, 엔진 실패, 종료로 나가도 지운다")
    func clearsWhenLeaving() async {
        let emergency = Harness(slider: 1.0)
        await emergency.start()
        emergency.boost(to: 1.5)
        emergency.controller.emergencyRelease()
        #expect(emergency.marker.writes == [true, false])

        let failure = Harness(slider: 1.0)
        await failure.start()
        failure.boost(to: 1.5)
        failure.engine.onEvent?(.turnedOff(.reapplyLimit))
        #expect(failure.marker.writes == [true, false])

        let shutdown = Harness(slider: 1.0)
        await shutdown.start()
        shutdown.boost(to: 1.5)
        shutdown.controller.shutDown {}
        #expect(shutdown.marker.writes == [true, false])
    }

    @Test("잠자기로 일시 정지가 되면 지우고, 깨어나 부스트하면 다시 쓴다")
    func pauseClearsAndWakeWrites() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.willSleep)
        #expect(h.marker.writes == [true, false])
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.marker.writes == [true, false, true])
    }

    @Test("표식이 있으면 probe가 available일 때 되돌리고, 표식을 지우고, 알린다")
    func recoversOnStart() async {
        let h = Harness(slider: 1.0, markerSet: true)
        #expect(h.marker.isSet)
        await h.start()
        #expect(h.engine.count(.restore) == 1)
        #expect(!h.marker.isSet)
        #expect(h.marker.writes == [false])
        #expect(h.controller.latestNotice == .crashRecovered(presetRestored: false))
        // 되돌리기는 probe 뒤다
        #expect(h.engine.calls == [.probe, .restore])
    }

    @Test("표식이 없으면 되돌리지 않는다")
    func noMarkerNoRestore() async {
        let h = Harness(slider: 1.0)
        await h.start()
        #expect(h.engine.count(.restore) == 0)
        #expect(h.controller.latestNotice == nil)
        #expect(h.marker.writes.isEmpty)
    }

    @Test("probe가 사용 불가면 표식을 남기고, 나중에 available이 되면 되돌린다")
    func keepsMarkerUntilAvailable() async {
        let h = Harness(slider: 1.0, availability: .unavailable(.capUnreadable), markerSet: true)
        await h.start()
        #expect(h.engine.count(.restore) == 0)
        #expect(h.marker.isSet)
        #expect(h.controller.latestNotice == nil)

        h.engine.availability = .available
        h.advance(.seconds(2))
        h.controller.menuOpened()
        await h.settle()
        #expect(h.engine.count(.restore) == 1)
        #expect(!h.marker.isSet)
        #expect(h.controller.latestNotice == .crashRecovered(presetRestored: false))
    }

    @Test("되돌리기는 한 번만 한다")
    func restoresOnce() async {
        let h = Harness(slider: 1.0, markerSet: true)
        await h.start()
        h.advance(.seconds(2))
        h.controller.menuOpened()
        await h.settle()
        #expect(h.engine.count(.restore) == 1)
    }

    @Test("UserDefaults 표식은 Bool 하나로 저장한다")
    func userDefaultsMarker() {
        let suite = "AppIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let marker = UserDefaultsCrashMarker(defaults: defaults)
        #expect(!marker.isSet)
        marker.set(true)
        #expect(marker.isSet)
        #expect(UserDefaultsCrashMarker(defaults: defaults).isSet)
        marker.set(false)
        #expect(!marker.isSet)
    }
}
