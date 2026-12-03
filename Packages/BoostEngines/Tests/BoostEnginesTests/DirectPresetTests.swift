import CoreGraphics
import Foundation
import Testing
@testable import BoostEngines
@testable import SystemBridge

// D 엔진 프리셋 자동 전환 (#104 2단계). 가짜 시스템·가짜 시계·가짜 프리셋 접근을 쓰고 하드웨어는 건드리지 않는다.

/// 정책을 만든 순서("xdr", "sdr")를 남긴다.
@MainActor
final class PolicyLog {
    private(set) var made: [String] = []
    func add(_ name: String) { made.append(name) }
}

/// 프리셋 시험 도우미. macOS를 흉내 낸다: 프리셋이 바뀌면 레벨·cap을 macOS 값으로 쓰고(SDR 500/500, XDR 600/600),
/// 스냅숏의 headroom도 프리셋을 따른다(SDR: NSScreen 1.0·Available 1.0, XDR: NSScreen 1.2·Available 7.09, Headroom은 늘 1.2).
@MainActor
final class PresetHarness {
    let system = FakeDirectSystem()
    let log = PresetCallLog()
    let store: FakePresetStore?
    let policies = PolicyLog()
    let engine: DirectEngine
    /// 목록에 쓴 ID 한 벌(이 Mac 또는 다른 기종)
    let ids: FakePresetIDs
    private(set) var events: [DirectEngineEvent] = []
    var hdrVisible: Bool? = false

    /// 받은 사건을 기록한다. `engine.onEvent`를 바꾸는 시험이 쓴다.
    func record(_ event: DirectEngineEvent) { events.append(event) }

    var presets: FakePresetAccess { system.presets }
    var framebuffer: FakeFramebuffer { system.framebuffer }
    var slider: FakeSlider { system.slider }

    /// `ids`가 `.other`면 다른 기종을 흉내 낸다(기종 `Mac17,6`, ID가 모두 다름). `active`를 주지 않으면 그 목록의 XDR이다.
    init(
        switches: Bool = true, saved: DisplayPresetID? = nil, active: DisplayPresetID? = nil, hasStore: Bool = true,
        accessError: DisplayPresetError? = nil, ids: FakePresetIDs = .thisMac
    ) {
        self.ids = ids
        let active = active ?? ids.xdr
        let store = hasStore ? FakePresetStore(saved: saved) : nil
        self.store = store
        let policies = policies
        engine = DirectEngine(
            configuration: DirectEngineConfiguration(
                nativeMaxNits: 500,
                makeHDRPolicy: { policies.add("xdr"); return BackOffWhileHDR() },
                switchesPresetWhileBoosting: switches,
                makeSDRPresetHDRPolicy: { policies.add("sdr"); return StayWhileHDR() },
                presetRestoreStore: store
            ),
            system: system
        )
        system.presetAccessError = accessError
        if ids != .thisMac {
            system.model = "Mac17,6"
            presets.list = FakePresetAccess.makeList(ids)
        }
        presets.active = active
        presets.log = log
        store?.log = log
        framebuffer.level = active == ids.sdr ? 500 : 600
        framebuffer.cap = framebuffer.level
        let framebuffer = framebuffer
        presets.onFlip = { id in
            let native: Double = id == ids.sdr ? 500 : 600  // macOS가 쓰는 값(100%)
            framebuffer.level = native
            framebuffer.cap = native
        }
        engine.onEvent = { [unowned self] in events.append($0) }
    }

    /// 지금 프리셋을 따르는 스냅숏 하나
    func push() {
        let now = system.now()
        let sdr = presets.active == ids.sdr
        let screen = sdr ? 1.0 : 1.2
        let effective = sdr ? 1.0 : 1.2  // min(Headroom 1.2, Available 1.0 또는 7.09)
        system.source.deliver(DisplaySnapshot(
            takenAt: now, level: framebuffer.level, nitsCap: framebuffer.cap, screenHeadroom: screen,
            sliderPosition: slider.value, hdrVisible: hdrVisible,
            brightnessCap: Timed(1600, readAt: now), cbdHeadroom: Timed(1.2, readAt: now), cbdRequestedHeadroom: nil,
            autoBrightness: Timed(false, readAt: now), cbdEffectiveHeadroom: Timed(effective, readAt: now)
        ))
    }

    /// 실제 소스처럼 250ms마다 스냅숏을 넣으며 시계를 흘린다.
    func run(_ duration: Duration) {
        var left = duration
        let tick = Duration.milliseconds(250)
        while left > .zero {
            let step = min(left, tick)
            system.advance(step)
            push()
            left -= step
        }
    }

    func probe() async { #expect(await engine.probe() == .available) }

    /// probe → apply → 스냅숏
    func boost(_ target: Double = 1000) async throws {
        await probe()
        try engine.apply(targetNits: target)
        push()
    }

    var selects: [String] { presets.selects.map { FakePresetAccess.name($0) } }
}

private let xdr = FakePresetAccess.xdr
private let sdr = FakePresetAccess.sdr
private let adobe = FakePresetAccess.adobe

// MARK: - 설정

@MainActor
@Suite("프리셋 설정")
struct PresetConfigurationTests {
    @Test("기본값: 자동 전환 끔, 저장소 없음, SDR 정책은 늘 stay")
    func defaults() {
        let configuration = DirectEngineConfiguration(nativeMaxNits: 500)
        #expect(!configuration.switchesPresetWhileBoosting)
        #expect(configuration.presetRestoreStore == nil)
        var policy = configuration.makeSDRPresetHDRPolicy()
        let now = ContinuousClock.now
        #expect(policy.update(hdrVisible: true, at: now) == .stay)
        #expect(policy.update(hdrVisible: false, at: now + .seconds(10)) == .stay)
    }

    @Test("시험용 ID 한 벌 둘은 서로 겹치지 않고 DisplayPresetID(hex:)로 만든 값이다 (앱 코드에는 ID 상수가 없다)")
    func testIDs() {
        let all = [FakePresetIDs.thisMac, .other].flatMap { [$0.xdr, $0.sdr, $0.adobe] }
        #expect(Set(all).count == 6)
        #expect(FakePresetIDs.thisMac.xdr.description == "58627742a50b43f0bfbab725628fcbc7")
        #expect(FakePresetIDs.thisMac.sdr.description == "b090775a2e2444dbb1eee57bfcb0b57a")
    }

    @Test("StayWhileHDR는 BoostEngines 것이고 늘 stay다")
    func stayPolicy() {
        var policy = StayWhileHDR()
        #expect(policy.update(hdrVisible: true, at: .now) == .stay)
    }

    @Test("저장소: 메모리 구현은 적고 지운다")
    func inMemoryStore() {
        let store = InMemoryPresetRestoreStore()
        #expect(store.savedPresetID == nil)
        store.save(xdr)
        #expect(store.savedPresetID == xdr)
        store.save(nil)
        #expect(store.savedPresetID == nil)
    }
}

// MARK: - 종류와 HDR 정책 고르기

@MainActor
@Suite("프리셋 종류와 HDR 정책")
struct PresetKindTests {
    @Test("presetKind: XDR, SDR, 그 밖의 프리셋")
    func kinds() async {
        for (active, expected) in [(xdr, DisplayPresetKind.xdr), (sdr, .sdr), (adobe, .other)] {
            let h = PresetHarness(active: active)
            await h.probe()
            #expect(h.engine.presetKind() == expected)
        }
    }

    @Test("presetKind는 읽지 못하면 nil: probe 전, 접근 실패, 대상 ID 없음, 읽기 실패, 지금 프리셋 없음")
    func nilKinds() async {
        let beforeProbe = PresetHarness()
        #expect(beforeProbe.engine.presetKind() == nil)

        let noAccess = PresetHarness(accessError: .symbolMissing("CoreDisplay_Display_CopyPreset"))
        await noAccess.probe()  // 프리셋 접근을 못 만들어도 probe 결과는 그대로다(S4)
        #expect(noAccess.engine.presetKind() == nil)

        let noSDR = PresetHarness()
        noSDR.presets.list.removeAll { $0.id == sdr }
        await noSDR.probe()
        #expect(noSDR.engine.presetKind() == nil)

        let noXDR = PresetHarness()
        noXDR.presets.list.removeAll { $0.id == xdr }
        await noXDR.probe()
        #expect(noXDR.engine.presetKind() == nil)

        let twice = PresetHarness()
        twice.presets.list.append(DisplayPreset(index: 3, id: xdr, name: "복사본"))
        await twice.probe()
        #expect(twice.engine.presetKind() == nil)  // 같은 ID가 두 번이면 어느 것인지 모른다

        let listFails = PresetHarness()
        listFails.presets.presetsFail = true
        await listFails.probe()
        #expect(listFails.engine.presetKind() == nil)

        let readFails = PresetHarness()
        await readFails.probe()
        readFails.presets.activeFails = true
        #expect(readFails.engine.presetKind() == nil)

        let none = PresetHarness()
        await none.probe()
        none.presets.active = nil
        #expect(none.engine.presetKind() == nil)
    }

    // `.other`는 켤 때 거부하므로(#104 R1) 이 시험에 없다. 정책 코드는 다음 버전을 위해 남겨 둔다.
    @Test("정책: .sdr은 SDR 정책, .xdr은 XDR 정책(켤 때)", arguments: [
        (FakePresetAccess.sdr, "sdr"), (FakePresetAccess.xdr, "xdr"),
    ])
    func policyChoice(active: DisplayPresetID, expected: String) async throws {
        let h = PresetHarness(switches: false, active: active)
        try await h.boost()
        #expect(h.policies.made.last == expected)
    }

    @Test("정책: 프리셋을 읽지 못하면 XDR 정책")
    func policyWhenUnknown() async throws {
        let h = PresetHarness(switches: false, accessError: .frameworkUnavailable("없음"))
        try await h.boost()
        #expect(h.policies.made.last == "xdr")
    }

    @Test("SDR 프리셋에서는 HDR이 보여도 물러나지 않는다(stay), XDR에서는 물러난다")
    func hdrBehavior() async throws {
        let onSDR = PresetHarness(switches: false, active: sdr)
        try await onSDR.boost()
        onSDR.run(.milliseconds(500))
        onSDR.hdrVisible = true
        onSDR.run(.seconds(1))
        #expect(!onSDR.events.contains(.backedOffForHDR))

        let onXDR = PresetHarness(switches: false, active: xdr)
        try await onXDR.boost()
        onXDR.run(.milliseconds(500))
        onXDR.hdrVisible = true
        onXDR.run(.seconds(1))
        #expect(onXDR.events.contains(.backedOffForHDR))
    }
}

// MARK: - 켤 때

@MainActor
@Suite("프리셋 자동 전환: 켤 때")
struct PresetBoostStartTests {
    @Test("전환하지 않는다: 자동 전환 끔, 저장소 없음, .sdr에서 시작, 프리셋 접근 없음 → 지금처럼 켜진다", arguments: [
        "끔", "저장소 없음", "sdr", "접근 없음",
    ])
    func noSwitch(case name: String) async throws {
        let h: PresetHarness
        switch name {
        case "끔": h = PresetHarness(switches: false)
        case "저장소 없음": h = PresetHarness(hasStore: false)
        case "sdr": h = PresetHarness(active: sdr)
        default: h = PresetHarness(accessError: .frameworkUnavailable("없음"))
        }
        try await h.boost()
        h.run(.seconds(1))
        #expect(h.presets.selects.isEmpty)
        #expect(h.store?.saves.isEmpty ?? true)
        #expect(!h.framebuffer.writes.isEmpty)
        #expect(h.events.isEmpty)
        #expect(h.engine.isSwitchingPreset == false)
    }

    @Test("R1: .other 프리셋에서 첫 apply는 unsupportedPreset을 던지고, 쓰기도 전환도 없고 엔진은 꺼진 상태다", arguments: [true, false])
    func otherPresetIsRejected(switches: Bool) async throws {
        let h = PresetHarness(switches: switches, active: adobe)
        await h.probe()
        let level = h.framebuffer.level
        let cap = h.framebuffer.cap
        #expect(throws: BoostEngineError.unavailable(.unsupportedPreset)) { try h.engine.apply(targetNits: 1000) }
        h.run(.seconds(3))
        #expect(h.framebuffer.writes.isEmpty)
        #expect(h.framebuffer.level == level && h.framebuffer.cap == cap)
        #expect(h.slider.sets.isEmpty)
        #expect(h.presets.selects.isEmpty)
        #expect(h.store?.saves.isEmpty ?? true)
        #expect(!h.system.source.isRunning)
        #expect(h.events.isEmpty)
    }

    @Test("R1: .other에서는 슬라이더가 맨 위가 아니어도 sliderNotAtTop이 아니라 unsupportedPreset이다 (검사 순서)")
    func otherPresetIsCheckedBeforeSlider() async throws {
        let h = PresetHarness(active: adobe)
        await h.probe()
        h.slider.value = 0.5
        #expect(throws: BoostEngineError.unavailable(.unsupportedPreset)) { try h.engine.apply(targetNits: 1000) }
    }

    @Test("R1 (I2): 프리셋을 읽지 못하면(nil) 막지 않고 지금처럼 부스트한다")
    func unreadablePresetStillBoosts() async throws {
        let h = PresetHarness(switches: false, accessError: .frameworkUnavailable("없음"))
        try await h.boost()
        h.run(.seconds(1))
        #expect(!h.framebuffer.writes.isEmpty)
        #expect(h.system.source.isRunning)
    }

    @Test("원래 ID 저장이 select보다 먼저다 (결정 4)")
    func savesBeforeSelect() async throws {
        let h = PresetHarness()
        try await h.boost()
        #expect(h.log.lines == ["save(xdr)", "select(sdr)"])
        #expect(h.store?.savedPresetID == xdr)
        #expect(h.engine.isSwitchingPreset)
    }

    @Test("확인과 안정 대기(확인 뒤 2.5초)가 끝나기 전에는 레벨·cap을 쓰지 않고, 끝난 뒤 쓴다")
    func waitsBeforeWriting() async throws {
        let h = PresetHarness()
        try await h.boost()
        h.run(.milliseconds(250))  // 200ms에 바뀌고 같은 때 확인된다
        #expect(h.events == [.presetSwitched(to: .sdr)])
        h.run(.milliseconds(2400))  // 확인(200ms) + 2.5초(2700ms)가 되기 전: t = 2650ms
        #expect(h.framebuffer.writes.isEmpty)
        #expect(h.engine.isSwitchingPreset)
        h.run(.milliseconds(250))  // t = 2900ms
        #expect(!h.engine.isSwitchingPreset)
        #expect(!h.framebuffer.writes.isEmpty)
        h.run(.milliseconds(500))
        #expect(h.framebuffer.level == 1000)  // 목표 1000 × SDR headroom 1.0
        #expect(h.framebuffer.cap == 1200)
        // macOS가 500/500을 쓴 것은 "덮어쓰기"가 아니다
        #expect(!h.events.contains { if case .overwritten = $0 { true } else { false } })
        #expect(h.events == [.presetSwitched(to: .sdr)])
    }

    @Test("확인 뒤 약 2.0초에 macOS가 레벨 500을 한 번 더 써도 덮어쓰기가 아니고, 2.5초 뒤 목표 레벨을 쓴다 (step3 S1·S3·S5·S7)")
    func macOSWritesAgainAfterTwoSeconds() async throws {
        let h = PresetHarness()
        try await h.boost()
        h.run(.milliseconds(2250))  // 확인(200ms) + 2.0초가 지난 때
        #expect(h.framebuffer.writes.isEmpty)
        h.framebuffer.level = 500  // macOS가 레벨을 한 번 더 쓴다
        h.framebuffer.cap = 500
        h.run(.milliseconds(250))  // t = 2500ms: 아직 안정 대기 중
        #expect(h.engine.isSwitchingPreset)
        #expect(h.framebuffer.writes.isEmpty)
        h.run(.seconds(2))
        #expect(!h.engine.isSwitchingPreset)
        #expect(h.framebuffer.level == 1000)
        #expect(h.framebuffer.cap == 1200)
        #expect(!h.events.contains { if case .overwritten = $0 { true } else { false } })
        #expect(!h.events.contains { if case .reapplied = $0 { true } else { false } })
        #expect(h.events == [.presetSwitched(to: .sdr)])
    }

    @Test("전환 중 apply가 다시 오면 목표만 바꾼다")
    func applyDuringSwitch() async throws {
        let h = PresetHarness()
        try await h.boost(1000)
        h.run(.milliseconds(250))
        try h.engine.apply(targetNits: 800)
        #expect(h.presets.selects.count == 1)
        h.run(.seconds(3))
        #expect(h.framebuffer.level == 800)
        #expect(h.presets.selects.count == 1)
    }

    @Test("확인 실패: 레벨을 한 번도 쓰지 않고 presetSwitchFailed로 끄고, XDR로 되돌리기를 시작한다 (결정 7)")
    func switchFails() async throws {
        let h = PresetHarness()
        h.presets.neverFlipsTo = [sdr]
        try await h.boost()
        h.run(.seconds(4))
        #expect(h.framebuffer.writes.isEmpty)
        #expect(h.events == [.turnedOff(.presetSwitchFailed), .presetSwitched(to: .xdr)])
        #expect(h.selects == ["sdr", "xdr"])  // 켤 때는 다시 시도하지 않는다. 그다음 되돌리기
        #expect(h.log.lines == ["save(xdr)", "select(sdr)", "select(xdr)", "save(nil)"])
        #expect(h.store?.savedPresetID == nil)
        #expect(!h.system.source.isRunning)
    }

    @Test("select가 던지면 바로 실패로 본다(3초를 기다리지 않는다)")
    func selectThrows() async throws {
        let h = PresetHarness()
        h.presets.selectError = .notFound(sdr)
        try await h.boost()
        h.system.advance(.milliseconds(10))
        #expect(h.events.contains(.turnedOff(.presetSwitchFailed)))
        // 되돌리기도 같은 select라 바로 실패한다. 되돌리기를 먼저 시작하므로 경고가 앞에 올 수 있다. 저장소는 그대로다(다음 실행이 다시 시도).
        #expect(h.events.contains(.presetSwitchUnconfirmed(target: .xdr)))
        #expect(h.store?.savedPresetID == xdr)
        #expect(h.framebuffer.writes.isEmpty)
    }
}

// MARK: - 끌 때

@MainActor
@Suite("프리셋 자동 전환: 끌 때")
struct PresetRestoreTests {
    /// 자동 전환으로 부스트가 완전히 켜진 상태까지 간다.
    private func boosted(_ h: PresetHarness) async throws {
        try await h.boost()
        h.run(.seconds(3))
        #expect(h.framebuffer.level == 1000)
    }

    @Test("release: 램프가 끝난 뒤에 되돌린다. 램프 중에는 select가 없다")
    func releaseRestoresAfterRamp() async throws {
        let h = PresetHarness()
        try await boosted(h)
        #expect(h.selects == ["sdr"])
        h.engine.release()
        h.system.advance(.milliseconds(100))
        #expect(h.selects == ["sdr"])  // 램프 중
        h.system.advance(.milliseconds(400))
        #expect(h.selects == ["sdr", "xdr"])
        h.run(.seconds(1))
        #expect(h.presets.active == xdr)
        #expect(h.store?.savedPresetID == nil)
        #expect(h.events.last == .presetSwitched(to: .xdr))
        #expect(h.slider.sets.isEmpty)  // 보통 끄기는 흔들지 않는다
    }

    @Test("되돌리기: 첫 3초 실패 → 한 번 더 → 성공이면 presetSwitched와 save(nil) (결정 6)")
    func restoreRetriesOnce() async {
        let h = PresetHarness(saved: xdr, active: sdr)
        await h.probe()
        h.presets.ignoredSelects = 1
        h.engine.reset()
        h.system.advance(.milliseconds(2900))
        #expect(h.selects == ["xdr"])
        h.system.advance(.milliseconds(300))  // 3초 지나 다시 시도
        #expect(h.selects == ["xdr", "xdr"])
        h.system.advance(.milliseconds(500))
        #expect(h.events == [.presetSwitched(to: .xdr)])
        #expect(h.store?.saves == [nil])
        #expect(h.presets.active == xdr)
    }

    @Test("되돌리기: 두 번 실패면 presetSwitchUnconfirmed이고 저장소는 그대로다")
    func restoreFailsTwice() async {
        let h = PresetHarness(saved: xdr, active: sdr)
        await h.probe()
        h.presets.neverFlipsTo = [xdr]
        h.engine.reset()
        h.system.advance(.seconds(7))
        #expect(h.selects == ["xdr", "xdr"])
        #expect(h.events == [.presetSwitchUnconfirmed(target: .xdr)])
        #expect(h.store?.savedPresetID == xdr)
        #expect(h.store?.saves.isEmpty == true)
    }

    @Test("reset: 되돌리기가 먼저이고 흔들기는 확인 + 2.5초 뒤다")
    func resetRestoresBeforeWiggle() async throws {
        let h = PresetHarness()
        try await boosted(h)
        h.engine.reset()
        #expect(h.selects == ["sdr", "xdr"])
        #expect(h.slider.sets.isEmpty)
        h.system.advance(.milliseconds(2500))  // 확인(약 250ms) + 2.5초가 되기 전
        #expect(h.slider.sets.isEmpty)
        h.system.advance(.milliseconds(500))
        #expect(!h.slider.sets.isEmpty)
        h.system.advance(.seconds(2))
        #expect(h.store?.savedPresetID == nil)
        #expect(h.presets.active == xdr)
        #expect(!h.events.contains { if case .resetUnverified = $0 { true } else { false } })
    }

    @Test("reset: 되돌리기가 실패하면 흔들기는 바로 간다(P5)")
    func resetWiggleAfterFailedRestore() async throws {
        let h = PresetHarness()
        try await boosted(h)
        h.presets.neverFlipsTo = [xdr]
        h.engine.reset()
        h.system.advance(.milliseconds(5900))
        #expect(h.slider.sets.isEmpty)  // 두 번째 3초가 끝나기 전
        h.system.advance(.milliseconds(300))
        #expect(h.events.contains(.presetSwitchUnconfirmed(target: .xdr)))
        #expect(!h.slider.sets.isEmpty)
        #expect(h.store?.savedPresetID == xdr)
    }

    @Test("reset: 지금이 XDR나 그 밖의 프리셋이면 되돌리지 않고 save(nil)", arguments: [FakePresetAccess.xdr, FakePresetAccess.adobe])
    func resetWhenNotSDR(active: DisplayPresetID) async {
        let h = PresetHarness(saved: xdr, active: active)
        await h.probe()
        h.engine.reset()
        h.system.advance(.seconds(1))
        #expect(h.presets.selects.isEmpty)
        #expect(h.store?.saves == [nil])
        #expect(h.events.isEmpty)
    }

    @Test("reset: 지금 프리셋을 읽지 못하면 저장소를 그대로 둔다(다음 실행이 다시 본다)")
    func resetWhenUnreadable() async {
        let h = PresetHarness(saved: xdr, active: sdr)
        await h.probe()
        h.presets.activeFails = true
        h.engine.reset()
        h.system.advance(.seconds(1))
        #expect(h.presets.selects.isEmpty)
        #expect(h.store?.savedPresetID == xdr)
        #expect(h.store?.saves.isEmpty == true)
    }

    @Test("reset는 저장소가 비어 있으면 지금과 똑같다: select 없음, 흔들기 바로")
    func resetWithoutSavedID() async throws {
        let h = PresetHarness(switches: false, active: sdr)
        try await h.boost()
        h.run(.seconds(1))
        h.engine.reset()
        #expect(!h.slider.sets.isEmpty)
        #expect(h.presets.selects.isEmpty)
    }

    @Test("reset는 어떤 상태에서도 던지지 않고 저장소의 ID를 되돌린다: 전환 확인 중, 안정 대기 중, 램프 중, 두 번 연속", arguments: [
        "확인 중", "안정 대기", "램프 중", "두 번 연속",
    ])
    func resetInAnyState(state: String) async throws {
        let h = PresetHarness()
        try await h.boost()
        switch state {
        case "확인 중": h.system.advance(.milliseconds(60))  // select는 했고 아직 안 바뀜
        case "안정 대기": h.run(.milliseconds(500))
        case "램프 중":
            h.run(.milliseconds(1500))
            h.system.advance(.milliseconds(40))
        default: h.run(.milliseconds(500))
        }
        h.engine.reset()
        if state == "두 번 연속" { h.engine.reset() }
        h.run(.seconds(6))
        #expect(h.presets.active == xdr)
        #expect(h.store?.savedPresetID == nil)
        #expect(h.events.contains(.presetSwitched(to: .xdr)))
        #expect(h.selects.filter { $0 == "xdr" }.count == 1)
        #expect(!h.system.source.isRunning)
        #expect(!h.engine.isSwitchingPreset)
    }

    @Test("확인되기 전에 reset해도 읽은 값(XDR)을 믿지 않고 select로 덮어쓴다")
    func resetDuringSwitchOverwrites() async throws {
        let h = PresetHarness()
        try await h.boost()
        h.system.advance(.milliseconds(60))  // select(sdr)는 나갔고 하드웨어는 아직 XDR
        #expect(h.presets.active == xdr)
        h.engine.reset()
        h.system.advance(.seconds(1))
        #expect(h.selects == ["sdr", "xdr"])
        #expect(h.presets.active == xdr)
    }

    @Test("restoreSystemValues: 저장소 ID + SDR → 되돌리고 save(nil), 흔들기는 그 뒤")
    func restoreSystemValuesRestores() async {
        let h = PresetHarness(saved: xdr, active: sdr)
        await h.probe()
        h.engine.restoreSystemValues()
        #expect(h.selects == ["xdr"])
        #expect(h.slider.sets.isEmpty)
        h.system.advance(.milliseconds(2500))
        #expect(h.slider.sets.isEmpty)
        h.system.advance(.milliseconds(1000))
        #expect(!h.slider.sets.isEmpty)
        #expect(h.store?.savedPresetID == nil)
        #expect(h.events == [.presetSwitched(to: .xdr)])
    }

    @Test("restoreSystemValues: 다른 프리셋이면 save(nil)만 하고 흔들기는 바로")
    func restoreSystemValuesOtherPreset() async {
        let h = PresetHarness(saved: xdr, active: adobe)
        await h.probe()
        h.engine.restoreSystemValues()
        #expect(h.presets.selects.isEmpty)
        #expect(h.store?.saves == [nil])
        #expect(!h.slider.sets.isEmpty)
    }

    @Test("restoreSystemValues: 읽지 못하면 저장소를 그대로 둔다")
    func restoreSystemValuesUnreadable() async {
        let h = PresetHarness(saved: xdr, active: sdr)
        await h.probe()
        h.presets.activeFails = true
        h.engine.restoreSystemValues()
        #expect(h.presets.selects.isEmpty)
        #expect(h.store?.savedPresetID == xdr)
    }

    @Test("restoreSystemValues: 두 번 실패하면 저장소는 그대로이고 경고, 흔들기는 간다")
    func restoreSystemValuesFails() async {
        let h = PresetHarness(saved: xdr, active: sdr)
        await h.probe()
        h.presets.neverFlipsTo = [xdr]
        h.engine.restoreSystemValues()
        h.system.advance(.seconds(7))
        #expect(h.events == [.presetSwitchUnconfirmed(target: .xdr)])
        #expect(h.store?.savedPresetID == xdr)
        #expect(!h.slider.sets.isEmpty)
    }

    @Test("저장소가 비어 있으면 restoreSystemValues는 지금과 같다: 프리셋을 건드리지 않고 흔든다")
    func restoreSystemValuesWithoutSaved() async {
        let h = PresetHarness(saved: nil, active: sdr)
        await h.probe()
        h.engine.restoreSystemValues()
        #expect(h.presets.selects.isEmpty)
        #expect(!h.slider.sets.isEmpty)
    }

    @Test("끄자마자 다시 켜면(되돌리기 중 apply) 되돌리기가 끝난 뒤 다시 SDR로 바꾸고 켠다")
    func reapplyDuringRestore() async throws {
        let h = PresetHarness()
        try await h.boost()
        h.run(.seconds(3))
        h.engine.release()
        h.system.advance(.milliseconds(400))  // 램프 끝, select(xdr) 나감
        #expect(h.selects == ["sdr", "xdr"])
        try h.engine.apply(targetNits: 900)
        h.run(.seconds(6))
        #expect(h.selects == ["sdr", "xdr", "sdr"])
        #expect(h.presets.active == sdr)
        #expect(h.store?.savedPresetID == xdr)
        #expect(h.framebuffer.level == 900)
    }
}

// MARK: - 감시와 메뉴

@MainActor
@Suite("프리셋 감시와 메뉴")
struct PresetWatchAndMenuTests {
    private func boosted(_ h: PresetHarness) async throws {
        try await h.boost()
        h.run(.seconds(3))
        #expect(h.framebuffer.level == 1000)
    }

    @Test("부스트 중 밖에서 프리셋이 바뀌면 끄고 되돌리지 않는다. 저장소는 지운다 (결정 5)")
    func changedOutside() async throws {
        let h = PresetHarness()
        try await boosted(h)
        h.presets.active = adobe
        h.run(.seconds(1))
        #expect(h.events.contains(.turnedOff(.presetChangedOutside)))
        #expect(h.store?.savedPresetID == nil)
        #expect(h.selects == ["sdr"])  // 되돌리는 select 없음
        #expect(!h.system.source.isRunning)
    }

    @Test("읽기 실패는 바뀐 것으로 보지 않는다")
    func readFailureIsNotAChange() async throws {
        let h = PresetHarness()
        try await boosted(h)
        h.presets.activeFails = true
        h.run(.seconds(3))
        #expect(!h.events.contains(.turnedOff(.presetChangedOutside)))
        #expect(h.system.source.isRunning)
    }

    @Test("감시는 자동 전환을 쓰는 설정일 때만 한다: 설정 끔이나 저장소 없음이면 지금 동작 그대로", arguments: [true, false])
    func noWatchWhenSwitchingIsOff(hasStore: Bool) async throws {
        let h = PresetHarness(switches: !hasStore, active: sdr, hasStore: hasStore)
        try await h.boost()
        h.run(.seconds(1))
        h.presets.active = adobe
        h.run(.seconds(3))
        #expect(!h.events.contains(.turnedOff(.presetChangedOutside)))
        #expect(h.system.source.isRunning)
    }

    @Test("켤 때 전환이 실패해 앱이 turnedOff를 받고 reset()을 다시 불러도(재진입) 되돌리기는 이어진다")
    func reentrantResetAfterSwitchFailure() async throws {
        let h = PresetHarness()
        h.presets.neverFlipsTo = [sdr]
        h.engine.onEvent = { [unowned h] event in
            h.record(event)
            if case .turnedOff = event { h.engine.reset() }  // 앱은 엔진이 꺼졌다는 알림을 받으면 reset()을 부른다
        }
        try await h.boost()
        h.run(.seconds(5))
        #expect(h.events.first == .turnedOff(.presetSwitchFailed))
        #expect(h.selects == ["sdr", "xdr"])  // 재진입한 reset()이 저장소를 지우거나 select를 다시 내지 않았다
        #expect(h.presets.active == xdr)
        #expect(h.store?.savedPresetID == nil)
        #expect(h.events.contains(.presetSwitched(to: .xdr)))
    }

    @Test("엔진이 전환 중일 때는 밖에서 바뀜으로 보지 않는다")
    func ownSwitchIsNotOutside() async throws {
        let h = PresetHarness()
        try await boosted(h)
        #expect(h.engine.setXDR(enabled: true))
        h.run(.seconds(4))
        #expect(!h.events.contains(.turnedOff(.presetChangedOutside)))
        #expect(h.system.source.isRunning)
    }

    @Test("setXDR: 프리셋을 모르거나 그 밖의 프리셋이면 false이고 아무것도 하지 않는다")
    func setXDRRejects() async {
        let unknown = PresetHarness(accessError: .frameworkUnavailable("없음"))
        await unknown.probe()
        #expect(unknown.engine.setXDR(enabled: true) == false)
        #expect(unknown.engine.setXDR(enabled: false) == false)

        let other = PresetHarness(saved: xdr, active: adobe)
        await other.probe()
        #expect(other.engine.setXDR(enabled: true) == false)
        #expect(other.engine.setXDR(enabled: false) == false)
        #expect(other.presets.selects.isEmpty)
        #expect(other.store?.saves.isEmpty == true)
    }

    @Test("setXDR: 이미 그쪽이면 true이고 select도 사건도 없다")
    func setXDRSameSide() async {
        let onXDR = PresetHarness(saved: xdr)
        await onXDR.probe()
        #expect(onXDR.engine.setXDR(enabled: true))
        #expect(onXDR.presets.selects.isEmpty)
        #expect(onXDR.store?.saves.isEmpty == true)
        #expect(onXDR.events.isEmpty)

        let onSDR = PresetHarness(active: sdr)
        await onSDR.probe()
        #expect(onSDR.engine.setXDR(enabled: false))
        #expect(onSDR.presets.selects.isEmpty)
        #expect(onSDR.events.isEmpty)
    }

    @Test("setXDR: 저장소를 지운 뒤 바꾸고 확인되면 presetSwitched (N6)")
    func setXDRSwitches() async {
        let h = PresetHarness(saved: xdr, active: sdr)
        await h.probe()
        #expect(h.engine.setXDR(enabled: true))
        #expect(h.log.lines == ["save(nil)", "select(xdr)"])
        h.system.advance(.seconds(1))
        #expect(h.events == [.presetSwitched(to: .xdr)])
        #expect(h.presets.active == xdr)
        #expect(h.store?.savedPresetID == nil)

        #expect(h.engine.setXDR(enabled: false))
        h.system.advance(.seconds(1))
        #expect(h.events == [.presetSwitched(to: .xdr), .presetSwitched(to: .sdr)])
        #expect(h.presets.active == sdr)
    }

    @Test("부스트 중 setXDR(true): 부스트 유지, 확인 + 2.5초 동안 쓰지 않고, 끝난 뒤 XDR 정책으로 다시 쓴다")
    func setXDRWhileBoosting() async throws {
        let h = PresetHarness()
        try await h.boost()
        h.run(.seconds(3))
        let writesBefore = h.framebuffer.writes.count
        #expect(h.policies.made.last == "sdr")

        #expect(h.engine.setXDR(enabled: true))
        h.run(.milliseconds(2500))  // 확인(약 250ms) + 2.5초가 되기 전
        #expect(h.framebuffer.writes.count == writesBefore)
        #expect(h.engine.isSwitchingPreset)
        h.run(.milliseconds(1500))
        #expect(!h.engine.isSwitchingPreset)
        #expect(h.policies.made.last == "xdr")
        h.run(.seconds(1))
        #expect(h.framebuffer.writes.count > writesBefore)
        #expect(h.framebuffer.level == 1000 * 1.2)
        // 덮어쓰기 추적이 비워져 macOS가 600/600을 쓴 것이 `overwritten`·`reapplied`로 나오지 않는다
        #expect(!h.events.contains { if case .overwritten = $0 { true } else { false } })
        #expect(!h.events.contains { if case .reapplied = $0 { true } else { false } })
        #expect(!h.events.contains { if case .turnedOff = $0 { true } else { false } })
        #expect(h.system.source.isRunning)
        // 이제 XDR 정책이라 HDR이 보이면 물러난다(back-off)
        h.hdrVisible = true
        h.run(.milliseconds(500))
        #expect(h.events.contains(.backedOffForHDR))
    }

    @Test("전환이 끝나면 덮어쓰기 추적(reapplyTimes)도 비운다: 앞서 다시 적용한 횟수가 새 프리셋의 한도에 섞이지 않는다")
    func setXDRClearsReapplyHistory() async throws {
        let h = PresetHarness()
        try await h.boost()
        h.run(.seconds(3))
        // macOS가 값을 두 번 덮어쓰고 엔진이 두 번 다시 적용한다(1분 안)
        for _ in 0..<2 {
            h.framebuffer.level = 700
            h.framebuffer.cap = 700
            h.run(.seconds(2))
        }
        let reapplied = { h.events.compactMap { event -> Int? in if case .reapplied(let n) = event { n } else { nil } } }
        #expect(reapplied() == [1, 2])

        #expect(h.engine.setXDR(enabled: true))
        h.run(.seconds(5))
        #expect(h.framebuffer.level == 1200)
        h.framebuffer.level = 900
        h.framebuffer.cap = 900
        h.run(.seconds(2))
        #expect(reapplied() == [1, 2, 1])  // 비우지 않았다면 3번째라 `3`이다
        #expect(!h.events.contains(.turnedOff(.reapplyLimit)))
    }

    @Test("부스트 중 setXDR(false): 안정 대기는 2.5초이고 SDR 정책(stay)으로 바뀐다")
    func setXDRFalseWhileBoosting() async throws {
        let h = PresetHarness(switches: false, active: xdr)
        try await h.boost()
        h.run(.seconds(3))
        #expect(h.policies.made.last == "xdr")
        #expect(h.engine.setXDR(enabled: false))
        h.run(.milliseconds(1250 + 500))  // 확인 + 1초는 지났지만 2.5초는 아니다
        #expect(h.engine.isSwitchingPreset)
        #expect(h.policies.made.last == "xdr")
        h.run(.milliseconds(1500))  // t = 3250ms: 확인(약 250ms) + 2.5초가 지났다
        #expect(!h.engine.isSwitchingPreset)
        #expect(h.policies.made.last == "sdr")
        h.run(.seconds(1))
        #expect(h.framebuffer.level == 1000)
    }

    @Test("부스트 중 setXDR 전환이 두 번 실패하면 경고만 알리고 부스트는 계속한다")
    func setXDRFailsWhileBoosting() async throws {
        let h = PresetHarness()
        try await h.boost()
        h.run(.seconds(3))
        h.presets.neverFlipsTo = [xdr]
        #expect(h.engine.setXDR(enabled: true))
        h.run(.seconds(8))
        #expect(h.events.contains(.presetSwitchUnconfirmed(target: .xdr)))
        #expect(!h.events.contains { if case .turnedOff = $0 { true } else { false } })
        #expect(h.system.source.isRunning)
        #expect(h.presets.active == sdr)
        #expect(!h.events.contains(.turnedOff(.presetChangedOutside)))  // 감시 기준이 실제로 읽은 값(SDR)으로 맞춰졌다
        #expect(h.framebuffer.level == 1000)
    }

    @Test("확인 중에 반대쪽으로 setXDR하면 앞 확인을 버리고 새 select로 덮어쓴다")
    func setXDRSupersedes() async throws {
        let h = PresetHarness(active: sdr)
        await h.probe()
        #expect(h.engine.setXDR(enabled: true))
        h.system.advance(.milliseconds(100))  // 아직 바뀌기 전
        #expect(h.engine.setXDR(enabled: false))  // 읽은 값은 아직 SDR이지만 곧 XDR로 바뀔 참이다
        h.system.advance(.seconds(1))
        #expect(h.selects == ["xdr", "sdr"])
        #expect(h.events.last == .presetSwitched(to: .sdr))
    }
}

// MARK: - SDR 프리셋 흔들기 끝의 cap 정리 (#104 step3 S4, d2-p3500-2)

@MainActor
@Suite("SDR 프리셋: 흔들기 뒤 cap 정리")
struct SDRCapCleanupTests {
    /// 부스트(레벨 1000, cap 1200)를 3초 한 SDR 프리셋. 슬라이더를 쓰면 macOS가 레벨만 `levelAfterWiggle`로 돌리고 cap은 그대로다
    /// (P3-500에서 본 모습). 자동 전환은 끈다.
    private func boosted(active: DisplayPresetID = sdr, levelAfterWiggle: Double = 500) async throws -> PresetHarness {
        let h = PresetHarness(switches: false, active: active)
        try await h.boost()
        h.run(.seconds(3))
        #expect(h.framebuffer.level == (active == xdr ? 1200 : 1000))
        let framebuffer = h.framebuffer
        h.slider.onSet = { _ in framebuffer.level = levelAfterWiggle }
        return h
    }

    private func capWrites(_ h: PresetHarness) -> [Double] {
        h.framebuffer.writes.filter { $0.key == .cap }.map(\.nits)
    }

    private func unverified(_ h: PresetHarness) -> [DirectEngineEvent] {
        h.events.filter { if case .resetUnverified = $0 { true } else { false } }
    }

    @Test("SDR, 쓴 적 있음, reset → 레벨 500·cap 1200이면 cap 500을 쓰고 확인된다. 두 번째 흔들기도 resetUnverified도 없다")
    func clearsCap() async throws {
        let h = try await boosted()
        let before = capWrites(h).count
        h.engine.reset()
        h.system.advance(.seconds(3))
        #expect(Array(capWrites(h).dropFirst(before)) == [500])
        #expect(h.framebuffer.level == 500)
        #expect(h.framebuffer.cap == 500)
        #expect(h.slider.sets.count == 2)  // 흔들기 한 번(흔들고 되돌림)
        #expect(unverified(h).isEmpty)
        #expect(!h.events.contains { if case .turnedOff = $0 { true } else { false } })
        #expect(h.presets.selects.isEmpty)
    }

    @Test("XDR 프리셋에서 관계식이 맞지 않으면 지금처럼 두 번째 흔들기를 하고 cap을 쓰지 않는다")
    func xdrUnchanged() async throws {
        let h = try await boosted(active: xdr)
        let before = capWrites(h).count
        h.engine.reset()
        h.system.advance(.seconds(3))
        #expect(capWrites(h).count == before)
        #expect(h.slider.sets.count == 4)  // 흔들기 두 번
        #expect(unverified(h) == [.resetUnverified(level: 500, cap: 1200)])
    }

    @Test("SDR인데 레벨이 N100이 아니면(480) cap을 쓰지 않고 지금 동작")
    func levelNotN100() async throws {
        let h = try await boosted(levelAfterWiggle: 480)
        let before = capWrites(h).count
        h.engine.reset()
        h.system.advance(.seconds(3))
        #expect(capWrites(h).count == before)
        #expect(h.slider.sets.count == 4)
        #expect(unverified(h) == [.resetUnverified(level: 480, cap: 1200)])
    }

    @Test("프리셋을 모르면(presetKind nil) cap을 쓰지 않고 지금 동작")
    func presetUnknown() async throws {
        let h = try await boosted()
        h.presets.activeFails = true
        #expect(h.engine.presetKind() == nil)
        let before = capWrites(h).count
        h.engine.reset()
        h.system.advance(.seconds(3))
        #expect(capWrites(h).count == before)
        #expect(h.slider.sets.count == 4)
        #expect(unverified(h) == [.resetUnverified(level: 500, cap: 1200)])
    }

    @Test("cap 쓰기가 던지거나 다시 읽은 값이 다르면 resetUnverified만 나고, 꺼짐도 되돌리기 재시작도 없다", arguments: ["던짐", "다시 읽은 값이 다름"])
    func writeFails(how: String) async throws {
        let h = try await boosted()
        let framebuffer = h.framebuffer
        let first = h.slider.onSet
        h.slider.onSet = { value in
            first?(value)
            if how == "던짐" { framebuffer.rejectStatus = 1 } else { framebuffer.applyWrites = false }
        }
        h.engine.reset()
        h.system.advance(.seconds(3))
        #expect(unverified(h) == [.resetUnverified(level: 500, cap: 1200)])
        #expect(!h.events.contains { if case .turnedOff = $0 { true } else { false } })
        #expect(h.slider.sets.count == 2)  // 두 번째 흔들기 없음
        #expect(h.presets.selects.isEmpty)  // 되돌리기도 다시 시작하지 않는다
        #expect(!h.engine.isSwitchingPreset)
    }

    @Test("restoreSystemValues()도 같은 정리를 한다 (SDR, 레벨 500·cap 1200)")
    func restoreSystemValuesClearsCap() async {
        let h = PresetHarness(switches: false, active: sdr)
        await h.probe()
        h.framebuffer.cap = 1200  // 앞 실행이 남긴 cap
        h.engine.restoreSystemValues()
        h.system.advance(.seconds(3))
        #expect(capWrites(h) == [500])
        #expect(h.framebuffer.level == 500)
        #expect(h.framebuffer.cap == 500)
        #expect(h.slider.sets.count == 2)
        #expect(h.events.isEmpty)
    }
}

// MARK: - PresetSwitcher

@MainActor
@Suite("PresetSwitcher")
struct PresetSwitcherTests {
    private func make(active: DisplayPresetID? = xdr) -> (FakeDirectSystem, PresetSwitcher) {
        let system = FakeDirectSystem()
        system.presets.system = system
        system.presets.active = active
        let switcher = PresetSwitcher(access: system.presets, schedule: { system.schedule(after: $0, $1) }, now: { system.now() })
        return (system, switcher)
    }

    @Test("이미 그 프리셋이면 select를 부르지 않는다")
    func alreadyThere() {
        let (system, switcher) = make(active: sdr)
        #expect(switcher.start(sdr, attempts: 2, force: false) { _ in Issue.record("불리면 안 된다") } == .alreadyThere)
        #expect(system.presets.selects.isEmpty)
        #expect(!switcher.isSwitching)
    }

    @Test("force면 이미 그 프리셋이어도 select를 부른다")
    func forced() {
        let (system, switcher) = make(active: sdr)
        var outcome: PresetSwitcher.Outcome?
        #expect(switcher.start(sdr, attempts: 1, force: true) { outcome = $0 } == .started)
        system.advance(.milliseconds(100))
        #expect(system.presets.selects == [sdr])
        #expect(outcome == .confirmed)
    }

    @Test("50ms마다 다시 읽는다: 200ms에 바뀌면 250ms 안에 확인")
    func polls() {
        let (system, switcher) = make()
        var outcome: PresetSwitcher.Outcome?
        _ = switcher.start(sdr, attempts: 1, force: false) { outcome = $0 }
        system.advance(.milliseconds(150))
        #expect(outcome == nil)
        system.advance(.milliseconds(100))
        #expect(outcome == .confirmed)
        #expect(system.pendingWork == 0)
    }

    @Test("3초 안에 안 바뀌면 시도 수만큼 다시 select하고, 다 쓰면 failed")
    func exhausts() {
        let (system, switcher) = make()
        system.presets.flipDelay = nil
        var outcome: PresetSwitcher.Outcome?
        _ = switcher.start(sdr, attempts: 2, force: false) { outcome = $0 }
        system.advance(.milliseconds(2950))
        #expect(system.presets.selects.count == 1)
        system.advance(.milliseconds(100))
        #expect(system.presets.selects.count == 2)
        #expect(outcome == nil)
        system.advance(.seconds(3))
        #expect(outcome == .failed)
        #expect(!switcher.isSwitching)
        #expect(system.pendingWork == 0)
    }

    @Test("select가 던지거나 false면 바로 다음 시도, 다 쓰면 start가 .failed로 돌려준다(completion은 불리지 않는다)")
    func immediateFailures() {
        let (system, switcher) = make()
        system.presets.selectError = .notFound(sdr)
        #expect(switcher.start(sdr, attempts: 2, force: false) { _ in Issue.record("불리면 안 된다") } == .failed)
        #expect(system.presets.selects.count == 2)

        system.presets.selectError = nil
        system.presets.selectResult = false
        #expect(switcher.start(sdr, attempts: 1, force: false) { _ in Issue.record("불리면 안 된다") } == .failed)
        #expect(!switcher.isSwitching)
    }

    @Test("cancel하면 completion을 부르지 않는다")
    func cancel() {
        let (system, switcher) = make()
        _ = switcher.start(sdr, attempts: 1, force: false) { _ in Issue.record("불리면 안 된다") }
        switcher.cancel()
        system.advance(.seconds(1))
        #expect(!switcher.isSwitching)
        #expect(system.pendingWork == 0)
    }

    @Test("진행 중에 새로 시작하면 앞 확인을 버리고, 지금 값이 목표여도 select를 부른다")
    func supersedes() {
        let (system, switcher) = make(active: xdr)
        _ = switcher.start(sdr, attempts: 1, force: false) { _ in Issue.record("앞 completion은 불리면 안 된다") }
        var outcome: PresetSwitcher.Outcome?
        #expect(switcher.start(xdr, attempts: 1, force: false) { outcome = $0 } == .started)
        system.advance(.seconds(1))
        #expect(system.presets.selects == [sdr, xdr])
        #expect(outcome == .confirmed)
    }
}

// MARK: - 키로 찾은 짝 (Q2, Q2-1)

@MainActor
@Suite("프리셋 짝: 다른 기종과 짝 없음")
struct PresetPairTests {
    private static let other = FakePresetIDs.other

    private func boosted(_ h: PresetHarness) async throws {
        try await h.boost()
        h.run(.seconds(3))
        #expect(h.framebuffer.level == 1000)
    }

    @Test("probe가 키로 짝을 찾아 읽기 전용으로 알린다: 이 Mac과 다른 기종, 이름은 목록의 이름")
    func pairIsReported() async {
        for ids in [FakePresetIDs.thisMac, Self.other] {
            let h = PresetHarness(ids: ids)
            #expect(h.engine.presetPair == nil)  // probe 전
            await h.probe()
            #expect(h.engine.presetPair?.xdr.id == ids.xdr)
            #expect(h.engine.presetPair?.sdr.id == ids.sdr)
            #expect(h.engine.presetPair?.xdr.name == "Apple XDR Display (P3-1600 nits)")
            #expect(h.engine.presetPair?.sdr.name == "Apple Display (P3-500 nits)")
        }
    }

    @Test("새 ID 목록(Mac17,6): presetKind가 XDR·SDR·그 밖을 가른다. 이 Mac의 ID는 그 밖의 프리셋이다")
    func kindsWithOtherIDs() async {
        for (active, expected) in [(Self.other.xdr, DisplayPresetKind.xdr), (Self.other.sdr, .sdr), (Self.other.adobe, .other)] {
            let h = PresetHarness(active: active, ids: Self.other)
            await h.probe()
            #expect(h.engine.modelSupport == .experimental)
            #expect(h.engine.presetKind() == expected)
        }
        let thisMacID = PresetHarness(active: FakePresetIDs.thisMac.xdr, ids: Self.other)
        await thisMacID.probe()
        #expect(thisMacID.engine.presetKind() == .other)
    }

    @Test("새 ID 목록: 켜면 찾은 SDR ID로 select하고 원래(XDR) ID를 먼저 적는다")
    func boostStartUsesFoundIDs() async throws {
        let h = PresetHarness(ids: Self.other)
        try await h.boost()
        #expect(h.log.lines == ["save(xdr)", "select(sdr)"])
        #expect(h.presets.selects == [Self.other.sdr])
        #expect(h.store?.savedPresetID == Self.other.xdr)
        h.run(.seconds(3))
        #expect(h.presets.active == Self.other.sdr)
        #expect(h.framebuffer.level == 1000)
    }

    @Test("새 ID 목록: 끄면 찾은 XDR ID로 되돌리고 저장소를 지운다")
    func restoreUsesFoundIDs() async throws {
        let h = PresetHarness(ids: Self.other)
        try await boosted(h)
        h.engine.release()
        h.run(.seconds(4))
        #expect(h.presets.selects == [Self.other.sdr, Self.other.xdr])
        #expect(h.presets.active == Self.other.xdr)
        #expect(h.store?.savedPresetID == nil)
        #expect(h.events.last == .presetSwitched(to: .xdr))
    }

    @Test("새 ID 목록: reset도 찾은 XDR ID로 되돌린다")
    func resetUsesFoundIDs() async throws {
        let h = PresetHarness(ids: Self.other)
        try await boosted(h)
        h.engine.reset()
        h.run(.seconds(5))
        #expect(h.presets.selects == [Self.other.sdr, Self.other.xdr])
        #expect(h.presets.active == Self.other.xdr)
    }

    @Test("새 ID 목록: 메뉴 토글(setXDR)이 찾은 ID로 바꾼다")
    func menuToggleUsesFoundIDs() async {
        let h = PresetHarness(ids: Self.other)
        await h.probe()
        #expect(h.engine.setXDR(enabled: false))
        h.system.advance(.seconds(1))
        #expect(h.presets.selects == [Self.other.sdr])
        #expect(h.engine.presetKind() == .sdr)
        #expect(h.engine.setXDR(enabled: true))
        h.system.advance(.seconds(1))
        #expect(h.presets.selects == [Self.other.sdr, Self.other.xdr])
        #expect(h.engine.presetKind() == .xdr)
    }

    @Test("새 ID 목록: 이전 실행이 저장소에 남긴 ID(찾은 XDR)를 켜는 순간이 아니라 되돌리기에서 쓴다")
    func restoreSavedID() async {
        let h = PresetHarness(saved: Self.other.xdr, active: Self.other.sdr, ids: Self.other)
        await h.probe()
        h.engine.reset()
        h.system.advance(.seconds(1))
        #expect(h.presets.selects == [Self.other.xdr])
        #expect(h.store?.savedPresetID == nil)
    }

    @Test("새 ID 목록: Photography 같은 그 밖의 프리셋은 unsupportedPreset이고 쓰기도 전환도 없다")
    func otherPresetRejected() async throws {
        let h = PresetHarness(active: Self.other.adobe, ids: Self.other)
        await h.probe()
        #expect(throws: BoostEngineError.unavailable(.unsupportedPreset)) { try h.engine.apply(targetNits: 1000) }
        h.run(.seconds(3))
        #expect(h.framebuffer.writes.isEmpty)
        #expect(h.presets.selects.isEmpty)
        #expect(h.store?.saves.isEmpty ?? true)
    }

    @Test("새 ID 목록: 부스트 중 밖에서 그 밖의 프리셋으로 바뀌면 끈다. 이 Mac의 ID로 바뀌어도 그 밖이다")
    func changedOutsideWithOtherIDs() async throws {
        let h = PresetHarness(ids: Self.other)
        try await boosted(h)
        h.presets.active = FakePresetIDs.thisMac.sdr
        h.run(.seconds(1))
        #expect(h.events.contains(.turnedOff(.presetChangedOutside)))
    }

    @Test("새 ID 목록: SDR 프리셋에서는 HDR이 보여도 물러나지 않는다(stay), XDR에서는 물러난다")
    func hdrPolicyWithOtherIDs() async throws {
        let onSDR = PresetHarness(switches: false, active: Self.other.sdr, ids: Self.other)
        try await onSDR.boost()
        onSDR.run(.milliseconds(500))
        onSDR.hdrVisible = true
        onSDR.run(.seconds(1))
        #expect(!onSDR.events.contains(.backedOffForHDR))

        let onXDR = PresetHarness(switches: false, active: Self.other.xdr, ids: Self.other)
        try await onXDR.boost()
        onXDR.run(.milliseconds(500))
        onXDR.hdrVisible = true
        onXDR.run(.seconds(1))
        #expect(onXDR.events.contains(.backedOffForHDR))
    }

    // MARK: 짝 없음 (Q2-1: 자동 전환만 빠지고 부스트는 된다)

    /// 짝이 없는 목록들. 이름과 목록을 돌려준다.
    private static func noPairLists() -> [(String, [DisplayPreset])] {
        let full = FakePresetAccess.makeList(.other)
        func with(_ index: Int, colorKeys: [String: String]? = nil, sdr: Double?? = nil, hdr: Double?? = nil) -> DisplayPreset {
            let p = full[index]
            return DisplayPreset(
                index: p.index, id: p.id, name: p.name, maxSDRNits: sdr ?? p.maxSDRNits, maxHDRNits: hdr ?? p.maxHDRNits,
                colorKeys: colorKeys ?? p.colorKeys)
        }
        return [
            ("SDR 프리셋 없음", [full[0], full[2]]),
            ("XDR 프리셋 없음", [full[1], full[2]]),
            ("SDR 쪽 색 키가 다름", [full[0], with(1, colorKeys: FakePresetAccess.adobeColorKeys), full[2]]),
            ("HDR 최대가 모두 1000 미만", [with(0, hdr: .some(900)), full[1], full[2]]),
            ("키를 못 읽음(빈 색 키)", full.map { DisplayPreset(index: $0.index, id: $0.id, name: $0.name) }),
            ("빈 목록", []),
        ]
    }

    @Test("짝이 없으면: 켜면 부스트되고, 자동 전환은 없고, presetKind는 nil이다", arguments: 0..<6)
    func noPairStillBoosts(caseIndex: Int) async throws {
        #expect(Self.noPairLists().count == 6)
        let (name, list) = Self.noPairLists()[caseIndex]
        let h = PresetHarness(ids: Self.other)
        h.presets.list = list
        try await h.boost()
        h.run(.seconds(3))
        #expect(h.engine.presetPair == nil, "\(name)")
        #expect(h.engine.presetKind() == nil, "\(name)")
        #expect(h.presets.selects.isEmpty, "\(name)")
        #expect(h.store?.saves.isEmpty ?? true, "\(name)")
        #expect(!h.framebuffer.writes.isEmpty, "\(name)")
        #expect(h.system.source.isRunning, "\(name)")
        #expect(!h.engine.isSwitchingPreset, "\(name)")
        #expect(!h.events.contains(.turnedOff(.presetSwitchFailed)), "\(name)")
    }

    @Test("짝이 없으면: 지금 프리셋이 Photography여도 막지 않는다(종류를 모름, I2)")
    func noPairDoesNotBlockOtherPreset() async throws {
        let h = PresetHarness(active: Self.other.adobe, ids: Self.other)
        h.presets.list.removeAll { $0.id == Self.other.sdr }
        try await h.boost()
        h.run(.seconds(1))
        #expect(!h.framebuffer.writes.isEmpty)
    }

    @Test("짝이 없으면: 메뉴 토글은 false이고 아무것도 하지 않는다. HDR 정책은 XDR 정책이다")
    func noPairMenuAndPolicy() async throws {
        let h = PresetHarness(switches: false, ids: Self.other)
        h.presets.list.removeAll { $0.id == Self.other.sdr }
        try await h.boost()
        #expect(h.engine.setXDR(enabled: false) == false)
        #expect(h.presets.selects.isEmpty)
        #expect(h.policies.made.last == "xdr")
    }

    @Test("다시 probe해서 목록이 바뀌면 짝도 바뀐다: 짝 없음 → 있음 → 읽기 실패 → nil")
    func reprobeUpdatesPair() async {
        let h = PresetHarness(ids: Self.other)
        let full = h.presets.list
        h.presets.list = [full[0]]
        await h.probe()
        #expect(h.engine.presetPair == nil)
        h.presets.list = full
        await h.probe()
        #expect(h.engine.presetPair?.xdr.id == Self.other.xdr)
        h.presets.presetsFail = true
        await h.probe()
        #expect(h.engine.presetPair == nil)
    }
}

// MARK: - 이 Mac

@MainActor
@Suite("프리셋 이 Mac")
struct PresetLiveTests {
    @Test("기종 목록 안의 Mac 공통: 프리셋 목록에서 키로 짝을 찾는다. 읽기만 하고 select는 부르지 않는다. 다른 Mac에서 이 테스트가 실패하면 앱 고장이 아니라 그 기종에서 짝을 못 찾은 것이다(기종 보고 자료: 실패 메시지를 그대로 알려 주세요)",
          .enabled(if: builtInDisplayID() != nil && liveModelIsListed()))
    func liveFindsPairOnListedModel() throws {
        let display = try #require(builtInDisplayID())
        let access = try CoreDisplayPresetAccess(display: display)
        let presets = try access.presets()
        let model = hardwareModelIdentifier() ?? "알 수 없음"
        let lines = presets.map { "\($0.name) (SDR \($0.maxSDRNits.map { "\($0)" } ?? "-"), HDR \($0.maxHDRNits.map { "\($0)" } ?? "-"))" }
        #expect(PresetPairing.find(in: presets) != nil, "기종 \(model), 유효 프리셋 \(presets.count)개: \(lines.joined(separator: "; "))")
    }

    @Test("이 Mac(MacBookPro18,1)만: 찾은 짝이 이 Mac의 XDR·SDR ID(테스트 안 상수)와 같다. 읽기만 하고 select는 부르지 않는다",
          .enabled(if: builtInDisplayID() != nil && hardwareModelIdentifier() == "MacBookPro18,1"))
    func liveDefaults() throws {
        let display = try #require(builtInDisplayID())
        let access = try CoreDisplayPresetAccess(display: display)
        let pair = try #require(PresetPairing.find(in: try access.presets()))
        #expect(pair.xdr.id == FakePresetIDs.thisMac.xdr)
        #expect(pair.sdr.id == FakePresetIDs.thisMac.sdr)
    }
}

/// 지금 기종이 기종 목록(`ModelSupport`: 확인됨 또는 실험적) 안인가
private func liveModelIsListed() -> Bool {
    hardwareModelIdentifier().flatMap { ModelSupport.of(model: $0) } != nil
}
