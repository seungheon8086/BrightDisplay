import Foundation
import Testing
@testable import BoostEngines
@testable import SystemBridge

// D 엔진 `resetKeepingPreset()`(잠자기용, #104 G1·G4)과 `hdrVisibilityChanged` 사건(F7).
// `PresetHarness`(DirectPresetTests.swift)의 가짜 시스템·시계·프리셋 접근을 쓴다.

private let xdr = FakePresetAccess.xdr
private let sdr = FakePresetAccess.sdr

@MainActor
@Suite("resetKeepingPreset: 잠자기용 reset")
struct ResetKeepingPresetTests {
    /// 자동 전환으로 SDR에서 부스트가 완전히 켜진 상태까지 간다.
    private func boosted() async throws -> PresetHarness {
        let h = PresetHarness()
        try await h.boost()
        h.run(.seconds(3))
        #expect(h.framebuffer.level == 1000)
        #expect(h.presets.active == sdr)
        // 슬라이더를 흔들면 macOS가 자기 값(SDR 100% = 500/500)을 다시 쓴다.
        let framebuffer = h.framebuffer
        h.slider.onSet = { _ in
            framebuffer.level = 500
            framebuffer.cap = 500
        }
        return h
    }

    @Test("자동 전환으로 SDR에서 부스트 중: select 없음, 저장소 ID 그대로, 흔들기 시작")
    func keepsPresetAndStoredID() async throws {
        let h = try await boosted()
        h.engine.resetKeepingPreset()
        #expect(h.selects == ["sdr"])  // 되돌리기 select 없음
        #expect(h.store?.savedPresetID == xdr)
        #expect(!h.slider.sets.isEmpty)  // 레벨·cap은 흔들어 되돌린다
        #expect(!h.system.source.isRunning)
        h.run(.seconds(3))
        #expect(h.selects == ["sdr"])
        #expect(h.presets.active == sdr)
        #expect(h.store?.savedPresetID == xdr)
        #expect(!h.events.contains { if case .resetUnverified = $0 { true } else { false } })
        #expect(!h.engine.isSwitchingPreset)
    }

    @Test("켤 때 전환이 확인 전(switching)이면 reset()과 같이 저장된 ID로 강제 되돌린다 (G4)")
    func switchingBehavesLikeReset() async throws {
        let h = PresetHarness()
        try await h.boost()
        h.system.advance(.milliseconds(60))  // select(sdr)는 나갔고 하드웨어는 아직 XDR
        #expect(h.presets.active == xdr)
        h.engine.resetKeepingPreset()
        h.run(.seconds(4))
        #expect(h.selects == ["sdr", "xdr"])
        #expect(h.presets.active == xdr)
        #expect(h.store?.savedPresetID == nil)
    }

    @Test("켤 때 전환이 확인된 뒤 안정 대기 중이면 프리셋을 두고 대기를 버린다")
    func settlingKeepsPreset() async throws {
        let h = PresetHarness()
        try await h.boost()
        h.run(.milliseconds(500))  // 확인됨, 안정 대기 중
        #expect(h.engine.isSwitchingPreset)
        h.engine.resetKeepingPreset()
        #expect(!h.engine.isSwitchingPreset)
        h.run(.seconds(4))
        #expect(h.selects == ["sdr"])
        #expect(h.store?.savedPresetID == xdr)
        #expect(h.presets.active == sdr)
    }

    @Test("메뉴 전환 중: 전환은 끝까지 가고 흔들기는 그 뒤에 한다")
    func menuTransitionFinishesFirst() async throws {
        let h = try await boosted()
        #expect(h.engine.setXDR(enabled: true))
        h.run(.milliseconds(300))
        h.engine.resetKeepingPreset()
        #expect(h.engine.isSwitchingPreset)
        #expect(h.slider.sets.isEmpty)  // 흔들기는 전환 뒤
        h.run(.milliseconds(1500))
        #expect(h.slider.sets.isEmpty)
        h.run(.seconds(2))
        #expect(!h.slider.sets.isEmpty)
        h.run(.seconds(2))
        #expect(h.selects == ["sdr", "xdr"])
        #expect(h.presets.active == xdr)
        #expect(h.store?.savedPresetID == nil)  // 메뉴 선택이라 저장소는 setXDR이 지웠다(N6)
    }

    @Test("resetKeepingPreset 뒤 apply(깨어남): 지금이 SDR이라 전환하지 않고 저장소 ID 그대로. 그 뒤 reset()은 XDR로 되돌린다")
    func wakeThenReset() async throws {
        let h = try await boosted()
        h.engine.resetKeepingPreset()
        h.run(.seconds(3))
        try h.engine.apply(targetNits: 1000)
        h.run(.seconds(3))
        #expect(h.selects == ["sdr"])  // 다시 전환하지 않았다
        #expect(h.store?.savedPresetID == xdr)
        #expect(h.presets.active == sdr)
        #expect(h.framebuffer.level == 1000)

        h.engine.reset()
        h.run(.seconds(6))
        #expect(h.selects == ["sdr", "xdr"])
        #expect(h.presets.active == xdr)
        #expect(h.store?.savedPresetID == nil)
    }

    @Test("쓴 적 없음(touched false): 아무 일 없고 던지지 않는다")
    func untouchedDoesNothing() async throws {
        let h = PresetHarness(active: sdr)
        await h.probe()
        h.engine.resetKeepingPreset()
        h.run(.seconds(2))
        #expect(h.selects.isEmpty)
        #expect(h.slider.sets.isEmpty)
        #expect(h.framebuffer.writes.isEmpty)
        // probe 전에도 안전하다
        let fresh = PresetHarness()
        fresh.engine.resetKeepingPreset()
        #expect(fresh.slider.sets.isEmpty)
    }

    @Test("두 번 연달아 불러도 안전하다: 흔들기는 한 번만 시작한다")
    func twiceIsSafe() async throws {
        let h = try await boosted()
        h.engine.resetKeepingPreset()
        let sets = h.slider.sets.count
        h.engine.resetKeepingPreset()
        #expect(h.slider.sets.count == sets)
        h.run(.seconds(3))
        #expect(h.selects == ["sdr"])
    }
}

@MainActor
@Suite("hdrVisibilityChanged 사건 (F7)")
struct HDRVisibilityEventTests {
    private func hdrEvents(_ h: PresetHarness) -> [Bool] {
        h.events.compactMap { if case .hdrVisibilityChanged(let visible) = $0 { visible } else { nil } }
    }

    /// 자동 전환을 끈 SDR 프리셋(HDR이 보여도 stay)에서 부스트가 켜진 상태
    private func boosted(hdr: Bool? = false) async throws -> PresetHarness {
        let h = PresetHarness(switches: false, active: sdr)
        h.hdrVisible = hdr
        try await h.boost()
        h.run(.seconds(3))
        return h
    }

    @Test("false → true → true → false 스냅숏에서 사건은 두 번(true, false)이다")
    func reportsChangesOnly() async throws {
        let h = try await boosted()
        #expect(hdrEvents(h).isEmpty)  // 켤 때 마지막으로 알린 값은 false
        h.hdrVisible = true
        h.push()
        h.push()
        h.hdrVisible = false
        h.push()
        #expect(hdrEvents(h) == [true, false])
    }

    @Test("nil 스냅숏은 무시한다: 마지막으로 알린 값이 그대로다")
    func nilIsIgnored() async throws {
        let h = try await boosted()
        h.hdrVisible = true
        h.push()
        h.hdrVisible = nil
        h.push()
        h.hdrVisible = true
        h.push()
        #expect(hdrEvents(h) == [true])
    }

    @Test("켤 때 HDR이 이미 보이면 첫 스냅숏에서 true를 낸다")
    func visibleAtStart() async throws {
        let h = PresetHarness(switches: false, active: sdr)
        h.hdrVisible = true
        try await h.boost()
        #expect(hdrEvents(h) == [true])
    }

    @Test("부스트 밖에서는 내지 않는다")
    func notOutsideBoost() async throws {
        let h = PresetHarness(switches: false, active: sdr)
        await h.probe()
        h.hdrVisible = true
        h.push()
        #expect(hdrEvents(h).isEmpty)
        try h.engine.apply(targetNits: 1000)
        h.engine.reset()
        h.push()
        #expect(hdrEvents(h) == [])
    }

    @Test("끌 때는 사건을 내지 않고 값만 false로 돌린다: 다시 켜면 true를 다시 낸다")
    func offIsSilentAndResets() async throws {
        let h = try await boosted(hdr: true)
        #expect(hdrEvents(h) == [true])
        h.engine.reset()
        h.run(.seconds(2))
        #expect(hdrEvents(h) == [true])  // false 사건 없음
        try h.engine.apply(targetNits: 1000)
        h.push()
        #expect(hdrEvents(h) == [true, true])
    }

    @Test("XDR 프리셋에서도 낸다: 물러남 정책과 따로 돈다")
    func worksOnXDR() async throws {
        let h = PresetHarness(switches: false, active: xdr)
        try await h.boost()
        h.run(.seconds(1))
        h.hdrVisible = true
        h.push()
        #expect(hdrEvents(h) == [true])
        #expect(h.events.contains(.backedOffForHDR))
    }
}
