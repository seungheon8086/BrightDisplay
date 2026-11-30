import SystemBridge
import Testing
@testable import BoostEngines

// 보통 끄기 `DirectEngine.release()` (#97, Q12–Q16). 흔들지 않고 macOS 100% 값(N100 × headroom)까지 곡선으로 내려온다.
// 가짜 시스템: 부스트 중 레벨 = target × 1.2, headroom 1.2, N100 500이면 macOS 100% 값은 600/600이다.

@MainActor
@Suite("D 엔진 release (보통 끄기)")
struct DirectReleaseTests {
    // MARK: 도우미

    /// 부스트를 끝까지 올려 둔 하니스. 스냅숏은 부스트 직후 것이 마지막이다.
    func boosted(_ target: Double = 600, headroom: Double = 1.2, brightnessCap: Double = 720, fixedPoint: Bool = false) async throws -> DirectHarness {
        let h = DirectHarness()
        h.headroom = headroom
        h.cbdHeadroom = headroom
        h.brightnessCap = brightnessCap
        h.framebuffer.storesFixedPoint = fixedPoint
        try await h.boost(target)
        return h
    }

    func levelWrites(_ h: DirectHarness, from index: Int) -> [Double] {
        h.framebuffer.writes.dropFirst(index).filter { $0.key == .level }.map(\.nits)
    }

    /// `index` 뒤의 쓰기만 재생하며 "레벨 ≤ cap"과 상한을 확인한다. 시작 값은 `start`.
    func expectInvariants(_ h: DirectHarness, from index: Int, start: (level: Double, cap: Double), sourceLocation: SourceLocation = #_sourceLocation) {
        var level = start.level, cap = start.cap
        for write in h.framebuffer.writes.dropFirst(index) {
            if write.key == .level { level = write.nits } else { cap = write.nits }
            #expect(level <= cap + 1e-9, "레벨 \(level) > cap \(cap)", sourceLocation: sourceLocation)
            #expect(level <= DirectEngine.levelLimitNits && cap <= DirectEngine.levelLimitNits, sourceLocation: sourceLocation)
        }
    }

    func failedOrOverwritten(_ events: [DirectEngineEvent]) -> Bool {
        events.contains {
            switch $0 {
            case .turnedOff, .overwritten, .resetUnverified: true
            default: false
            }
        }
    }

    // MARK: 정상 경로

    @Test("부스트 720/720에서 release: 내림 곡선 32단계로 600까지, 그다음 cap 600, 슬라이더는 건드리지 않는다")
    func rampsDownWithoutWiggle() async throws {
        let h = try await boosted()
        #expect(h.framebuffer.level == 720 && h.framebuffer.cap == 720)
        let before = h.framebuffer.writes.count

        h.engine.release()
        #expect(levelWrites(h, from: before).count == 1, "첫 단계는 바로 쓴다")
        h.system.advance(.milliseconds(300))

        #expect(levelWrites(h, from: before) == DirectEngine.rampLevels(from: 720, to: 600))
        let after = Array(h.framebuffer.writes.dropFirst(before))
        #expect(after.count == 33)
        #expect(after.last?.key == .cap && after.last?.nits == 600, "레벨을 다 쓴 뒤 cap")
        #expect(after.dropLast().allSatisfy { $0.key == .level })
        #expect(h.framebuffer.level == 600 && h.framebuffer.cap == 600)
        #expect(h.slider.sets.isEmpty && h.slider.smoothSets.isEmpty, "흔들지 않는다")
        #expect(h.system.pendingWork == 0)
        #expect(!h.system.source.isRunning, "스냅숏 지켜보기도 멈췄다")
        #expect(!failedOrOverwritten(h.events))
        expectInvariants(h, from: before, start: (720, 720))
    }

    @Test("단계 간격은 8ms이다 (부스트 램프와 같은 일정)")
    func stepInterval() async throws {
        let h = try await boosted()
        let before = h.framebuffer.writes.count
        h.engine.release()
        for done in 1..<32 {
            h.system.advance(.milliseconds(7))
            #expect(levelWrites(h, from: before).count == done)
            h.system.advance(.milliseconds(1))
            #expect(levelWrites(h, from: before).count == done + 1)
        }
    }

    @Test("끝난 뒤에는 쓴 적이 풀려, 다음 reset()이 흔들지 않는다")
    func touchedIsCleared() async throws {
        let h = try await boosted()
        h.engine.release()
        h.system.advance(.milliseconds(300))
        h.engine.reset()
        h.finishWiggle()
        #expect(h.slider.sets.isEmpty)
        h.engine.release()  // 풀린 뒤의 release도 흔들지 않는다
        h.finishWiggle()
        #expect(h.slider.sets.isEmpty)
    }

    @Test("cap이 레벨보다 높게 쓰여 있어도(1200) 600/600으로 내려온다")
    func capHigherThanLevel() async throws {
        let h = try await boosted(brightnessCap: 1600)
        #expect(h.framebuffer.level == 720 && h.framebuffer.cap == 1200)
        let before = h.framebuffer.writes.count
        h.engine.release()
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 600 && h.framebuffer.cap == 600)
        #expect(h.framebuffer.writes.last?.key == .cap)
        #expect(h.slider.sets.isEmpty)
        expectInvariants(h, from: before, start: (720, 1200))
    }

    @Test("headroom 1.0이면 목표는 N100 500이다")
    func headroomOne() async throws {
        let h = try await boosted(550, headroom: 1.0, brightnessCap: 1600)
        #expect(h.framebuffer.level == 550)
        h.engine.release()
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 500 && h.framebuffer.cap == 500)
        #expect(h.slider.sets.isEmpty)
    }

    @Test("목표가 지금 레벨보다 높아도(headroom이 올랐다) cap과 레벨을 목표로 맞춘다. 레벨 ≤ cap")
    func goalAboveLevel() async throws {
        // 레벨 550, cap 560. headroom이 1.3으로 올라 목표 650이 쓰여 있는 cap보다 높다: cap을 먼저 올려야 한다.
        let h = try await boosted(550, headroom: 1.0, brightnessCap: 560)
        #expect(h.framebuffer.level == 550 && h.framebuffer.cap == 560)
        h.headroom = 1.3
        h.cbdHeadroom = 1.3
        h.push()
        let before = h.framebuffer.writes.count
        h.engine.release()
        #expect(h.framebuffer.writes.dropFirst(before).first.map { $0.key == .cap && $0.nits == 650 } == true)
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 650 && h.framebuffer.cap == 650)
        #expect(h.slider.sets.isEmpty)
        expectInvariants(h, from: before, start: (550, 560))
    }

    @Test("프레임버퍼가 16.16 눈금으로 반올림해 저장해도, B가 599.99993896이어도 흔들지 않고 끝난다")
    func fixedPointFramebuffer() async throws {
        let h = DirectHarness()
        h.brightnessCap = 720
        h.framebuffer.storesFixedPoint = true
        h.framebuffer.level = 599.99993896
        h.framebuffer.cap = 599.99993896
        try await h.boost(600)
        #expect(abs(h.framebuffer.level - 720) < 1)
        // 목표가 눈금에 안 맞는 headroom(1.19999)도 1nit 안이면 확인된다
        h.headroom = 1.19999
        h.cbdHeadroom = 1.19999
        h.push()
        h.engine.release()
        h.system.advance(.milliseconds(300))
        #expect(abs(h.framebuffer.level - 600) < 1 && abs(h.framebuffer.cap - 600) < 1)
        #expect(h.slider.sets.isEmpty)
        #expect(!failedOrOverwritten(h.events))
    }

    // MARK: 흔들기로 물러남

    @Test("끝난 뒤 다시 읽은 값이 목표와 다르면 흔들기 1번으로 물러난다")
    func mismatchWiggles() async throws {
        let h = try await boosted()
        // cap을 쓰면 레벨이 같이 움직이는 하드웨어: 쓰기 확인(쓴 키)은 통과하지만 끝 확인에서 틀린다
        h.framebuffer.afterWrite = { [unowned h] key, _ in
            if key == .cap { h.framebuffer.level = 650 }
        }
        // 흔들기는 macOS가 자기 값(600/600)을 다시 쓰게 한다
        h.slider.onSet = { [unowned h] value in
            if value == 1 { h.framebuffer.level = 600; h.framebuffer.cap = 600 }
        }
        h.engine.release()
        h.system.advance(.milliseconds(300))
        #expect(h.slider.sets.count == 1, "흔들기 시작")
        h.finishWiggle()
        #expect(h.slider.sets.count == 2, "흔들어 놓고 되돌렸다")
        #expect(!h.events.contains { if case .turnedOff = $0 { true } else { false } }, "엔진 오류로 알리지 않는다")
    }

    @Test("headroom이 없으면 곡선 없이 바로 흔든다")
    func noHeadroom() async throws {
        let h = try await boosted()
        h.headroom = nil
        h.push()
        let before = h.framebuffer.writes.count
        h.engine.release()
        #expect(h.framebuffer.writes.count == before)
        #expect(h.slider.sets.count == 1)
        h.finishWiggle()
    }

    @Test("headroom이 유한한 양수가 아니면 바로 흔든다", arguments: [0.0, -1.0, Double.nan, Double.infinity])
    func badHeadroom(headroom: Double) async throws {
        let h = try await boosted()
        h.headroom = headroom
        h.push()
        let before = h.framebuffer.writes.count
        h.engine.release()
        #expect(h.framebuffer.writes.count == before)
        #expect(h.slider.sets.count == 1)
        h.finishWiggle()
    }

    @Test("스냅숏이 너무 오래됐으면 바로 흔든다")
    func staleSnapshot() async throws {
        let h = try await boosted()
        h.system.advance(DirectEngine.releaseSnapshotMaxAge + .milliseconds(100))
        let before = h.framebuffer.writes.count
        h.engine.release()
        #expect(h.framebuffer.writes.count == before)
        #expect(h.slider.sets.count == 1)
        h.finishWiggle()
    }

    @Test("슬라이더를 읽지 못하면 흔들기(reset)로 물러난다")
    func sliderUnreadable() async throws {
        let h = try await boosted()
        h.slider.getFails = true
        h.engine.release()
        h.slider.getFails = false
        h.finishWiggle()  // 흔들기 시작 때 읽기가 실패하면 흔들 수 없어 사건만 난다. 어느 쪽이든 던지지 않고 곡선도 쓰지 않는다.
        #expect(h.framebuffer.level == 720 && h.framebuffer.cap == 720)
        #expect(h.system.pendingWork == 0)
    }

    // MARK: 슬라이더가 이미 내려감 (Q16)

    @Test("슬라이더가 이미 맨 위 아래이면 쓰기도 흔들기도 없이 손을 뗀다")
    func sliderAlreadyBelowTop() async throws {
        let h = try await boosted()
        h.slider.value = 0.9
        let before = h.framebuffer.writes.count
        h.engine.release()
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.writes.count == before)
        #expect(h.slider.sets.isEmpty)
        #expect(h.system.pendingWork == 0)
        h.engine.reset()
        h.finishWiggle()
        #expect(h.slider.sets.isEmpty, "쓴 적이 풀렸다")
    }

    @Test("램프 중 슬라이더가 내려가면 그 단계부터 쓰기를 멈추고 흔들지 않는다")
    func sliderDropsDuringRamp() async throws {
        let h = try await boosted()
        let before = h.framebuffer.writes.count
        h.engine.release()
        h.system.advance(.milliseconds(40))  // 6단계까지
        let written = h.framebuffer.writes.count
        #expect(levelWrites(h, from: before).count == 6)

        h.slider.value = 15.0 / 16  // 다음 키가 슬라이더를 내렸다
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.writes.count == written, "그 단계부터 쓰지 않는다")
        #expect(h.slider.sets.isEmpty)
        #expect(h.system.pendingWork == 0)
        #expect(!failedOrOverwritten(h.events))
        h.engine.reset()
        h.finishWiggle()
        #expect(h.slider.sets.isEmpty, "쓴 적이 풀렸다")
    }

    @Test("램프 중 슬라이더를 읽지 못하면 흔들기로 물러난다")
    func sliderUnreadableDuringRamp() async throws {
        let h = try await boosted()
        h.engine.release()
        h.system.advance(.milliseconds(40))
        h.slider.getFails = true
        h.system.advance(.milliseconds(16))
        h.slider.getFails = false
        h.finishWiggle()
        #expect(h.system.pendingWork == 0)
        #expect(h.framebuffer.level > 600, "램프는 멈췄다")
    }

    // MARK: 램프 중 다른 호출

    @Test("램프 중 apply: 보통 끄기 램프를 버리고, 마지막으로 쓴 레벨에서 부스트 램프로 다시 시작한다")
    func applyDuringRelease() async throws {
        let h = try await boosted(brightnessCap: 1600)
        let before = h.framebuffer.writes.count
        h.engine.release()
        h.system.advance(.milliseconds(40))
        let last = h.framebuffer.level
        #expect(last < 720 && last > 600)
        let mid = h.framebuffer.writes.count

        try h.engine.apply(targetNits: 700)  // 레벨 840
        let first = try #require(levelWrites(h, from: mid).first)
        #expect(first > last && first < 840, "마지막으로 쓴 레벨 \(last)에서 840으로 올라가는 첫 단계")
        #expect(h.system.pendingWork == 1, "옛 램프의 예약은 취소됐다")
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 840)
        #expect(!h.framebuffer.writes.dropFirst(before).contains { $0.key == .cap && $0.nits == 600 }, "보통 끄기의 cap은 쓰지 않았다")
        #expect(h.slider.sets.isEmpty)
        #expect(h.system.source.isRunning, "부스트 지켜보기가 다시 시작됐다")
        #expect(!failedOrOverwritten(h.events))
        expectInvariants(h, from: before, start: (720, 1200))
    }

    @Test("램프 중 reset(): 지금 reset() 그대로 램프를 멈추고 흔든다")
    func resetDuringRelease() async throws {
        let h = try await boosted()
        // macOS가 슬라이더를 따라 자기 값(600/600)을 다시 쓴다
        h.slider.onSet = { [unowned h] value in
            if value == 1 { h.framebuffer.level = 600; h.framebuffer.cap = 600 }
        }
        h.engine.release()
        h.system.advance(.milliseconds(40))
        let written = h.framebuffer.writes.count
        h.engine.reset()
        #expect(h.slider.sets.count == 1, "쓴 적이 있으니 흔든다")
        h.finishWiggle()
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.writes.count == written, "남은 단계는 쓰지 않는다")
        #expect(h.system.pendingWork == 0)
    }

    @Test("램프 중에는 스냅숏이 와도 덮어쓰기 판단·다시 적용을 하지 않는다")
    func snapshotsDoNotInterfere() async throws {
        let h = try await boosted()
        let before = h.framebuffer.writes.count
        h.engine.release()
        h.system.advance(.milliseconds(40))
        h.push()  // 지켜보기는 멈춰 있어 받지 않는다
        h.system.advance(.milliseconds(300))
        #expect(levelWrites(h, from: before) == DirectEngine.rampLevels(from: 720, to: 600))
        #expect(h.events.isEmpty)
    }

    @Test("release를 두 번 연속 불러도 램프는 마지막으로 쓴 레벨에서 이어진다")
    func releaseTwice() async throws {
        let h = try await boosted()
        let before = h.framebuffer.writes.count
        h.engine.release()
        h.system.advance(.milliseconds(40))
        let last = h.framebuffer.level
        h.engine.release()
        let first = try #require(levelWrites(h, from: before).dropFirst(6).first)
        #expect(first < last, "마지막 레벨에서 다시 내려간다(처음으로 튀지 않는다)")
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 600 && h.framebuffer.cap == 600)
        #expect(h.slider.sets.isEmpty)
        expectInvariants(h, from: before, start: (720, 720))
    }

    @Test("부스트 램프 도중(올라가는 중)에 release면 마지막으로 쓴 레벨에서 내려온다")
    func releaseDuringBoostRamp() async throws {
        let h = DirectHarness()
        h.brightnessCap = 1600
        #expect(await h.engine.probe() == .available)
        try h.engine.apply(targetNits: 1000)  // 1200까지 오르는 램프
        h.push()
        h.system.advance(.milliseconds(40))
        let last = h.framebuffer.level
        #expect(last > 600 && last < 1200)
        let index = h.framebuffer.writes.count
        h.engine.release()
        h.system.advance(.milliseconds(300))
        #expect(levelWrites(h, from: index) == DirectEngine.rampLevels(from: last, to: 600))
        #expect(h.framebuffer.level == 600 && h.framebuffer.cap == 600)
        #expect(h.slider.sets.isEmpty)
        expectInvariants(h, from: index, start: (last, 1200))
    }

    @Test("내림·다시 올림·다시 내림이 섞여도 모든 쓰기에서 레벨 ≤ cap이고 둘 다 상한 이하다")
    func mixedSequence() async throws {
        let h = try await boosted(800, brightnessCap: 1600)  // 레벨 960, cap 1200
        let before = h.framebuffer.writes.count
        h.engine.release()
        h.system.advance(.milliseconds(50))
        try h.engine.apply(targetNits: 900)  // 1080으로 다시 올림
        h.system.advance(.milliseconds(30))
        h.engine.release()
        h.system.advance(.milliseconds(300))
        expectInvariants(h, from: before, start: (960, 1200))
        #expect(h.framebuffer.level == 600 && h.framebuffer.cap == 600)
        #expect(h.slider.sets.isEmpty)
        #expect(!failedOrOverwritten(h.events))
    }

    // MARK: 아무 상태에서나 안전

    @Test("쓴 적이 없으면(probe만) release는 아무것도 쓰지 않는다")
    func neverTouched() async {
        let h = DirectHarness()
        #expect(await h.engine.probe() == .available)
        h.engine.release()
        h.finishWiggle()
        #expect(h.framebuffer.writes.isEmpty)
        #expect(h.slider.sets.isEmpty)
    }

    @Test("probe 전에도, 두 번 연속으로도 부를 수 있다")
    func anyState() {
        let h = DirectHarness()
        h.engine.release()
        h.engine.release()
        #expect(h.framebuffer.writes.isEmpty && h.slider.sets.isEmpty)
    }

    @Test("흔드는 중에 부르면 흔들기가 끝까지 가고 또 흔들지 않는다")
    func whileWiggling() async throws {
        let h = try await boosted()
        h.engine.reset()
        #expect(h.slider.sets.count == 1)
        h.engine.release()
        h.finishWiggle()
        #expect(h.slider.sets.count == 2, "흔들기 한 번(흔들고 되돌림)")
        #expect(h.system.pendingWork == 0)
    }

    @Test("release 뒤 다시 apply하면 처음부터 켜는 것처럼 동작한다")
    func boostAgainAfterRelease() async throws {
        let h = try await boosted(brightnessCap: 1600)
        h.engine.release()
        h.system.advance(.milliseconds(300))
        h.framebuffer.level = 600
        h.framebuffer.cap = 600
        try h.engine.apply(targetNits: 700)
        h.push()
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 840)
        #expect(!failedOrOverwritten(h.events))
    }
}

@MainActor
@Suite("OverlayEngine release")
struct OverlayReleaseTests {
    @Test("release는 reset과 같다: 켜져 있던 오버레이를 숨긴다")
    func sameAsReset() async throws {
        let (engine, system) = await makeProbedEngine()
        try engine.apply(targetNits: 800)
        engine.release()
        #expect(isOff(engine, system))
        #expect(system.hideCount == 1)
    }

    @Test("꺼진 상태에서 불러도, 두 번 불러도 된다")
    func fromOff() async {
        let (engine, system) = await makeProbedEngine()
        engine.release()
        engine.release()
        #expect(isOff(engine, system))
    }
}
