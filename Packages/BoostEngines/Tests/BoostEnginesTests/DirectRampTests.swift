import SystemBridge
import Testing
@testable import BoostEngines

// 램프 곡선과 램프 중 다시 시작 (#95, #88 ②). 표는 `DirectRampCurve`, 엔진 동작은 `DirectEngine`.

@Suite("D 램프 곡선 (순수 계산)")
struct DirectRampCurveTests {
    static let ratios = (1...9).map { Double($0) / 10 }

    @Test("32단계이고 마지막 값은 정확히 끝 값이다(오름·내림)")
    func countAndLast() {
        #expect(DirectEngine.rampSteps == 32)
        let up = DirectEngine.rampLevels(from: 600, to: 1200)
        let down = DirectEngine.rampLevels(from: 1200, to: 600)
        #expect(up.count == 32)
        #expect(down.count == 32)
        #expect(up.last == 1200)
        #expect(down.last == 600)
    }

    @Test("오름은 단조 증가, 내림은 단조 감소다(같은 값 이어짐은 허용)")
    func monotone() {
        let up = DirectEngine.rampLevels(from: 600, to: 1200)
        let down = DirectEngine.rampLevels(from: 1200, to: 600)
        #expect(zip(up, up.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(zip(down, down.dropFirst()).allSatisfy { $0 >= $1 })
        // 오름은 처음부터 끝까지 움직인다
        #expect(up.first! > 600)
        #expect(down.first! < 1200)
    }

    @Test("표 값: 시간 비율 0.1 … 0.9에서의 진행률", arguments: [true, false])
    func tableValues(rising: Bool) {
        let from = rising ? 600.0 : 1200.0, to = rising ? 1200.0 : 600.0
        let levels = DirectEngine.rampLevels(from: from, to: to)
        let table = rising ? DirectRampCurve.rising : DirectRampCurve.falling
        for (k, ratio) in Self.ratios.enumerated() {
            // 단계 위치 ratio × 32(3.2 … 28.8번째)의 레벨을 이웃 두 단계에서 선형으로 읽는다. 0번째는 시작 값이다.
            let position = ratio * Double(DirectEngine.rampSteps)
            let lower = Int(position)
            let a = lower == 0 ? from : levels[lower - 1]
            let b = levels[lower]
            let level = a + (b - a) * (position - Double(lower))
            let progress = (level - from) / (to - from)
            #expect(abs(progress - table[k + 1]) <= 0.01, "비율 \(ratio): 진행률 \(progress), 표 \(table[k + 1])")
        }
    }

    @Test("표와 보간: 양 끝은 0과 1, 표 칸은 그대로, 사이는 선형, 범위 밖은 끝으로")
    func progress() {
        for isRising in [true, false] {
            #expect(DirectRampCurve.progress(at: 0, rising: isRising) == 0)
            #expect(DirectRampCurve.progress(at: 1, rising: isRising) == 1)
            #expect(DirectRampCurve.progress(at: -0.5, rising: isRising) == 0)
            #expect(DirectRampCurve.progress(at: 2, rising: isRising) == 1)
        }
        #expect(abs(DirectRampCurve.progress(at: 0.3, rising: true) - 0.46) < 1e-12)
        #expect(abs(DirectRampCurve.progress(at: 0.3, rising: false) - 0.62) < 1e-12)
        #expect(abs(DirectRampCurve.progress(at: 0.05, rising: true) - 0.075) < 1e-12)
        #expect(abs(DirectRampCurve.progress(at: 0.25, rising: false) - 0.535) < 1e-12)
    }

    @Test("시작 = 끝이면 램프가 없다")
    func noRamp() {
        #expect(DirectEngine.rampLevels(from: 900, to: 900).isEmpty)
    }

    @Test("모든 단계가 시작과 끝 사이에 있다(넘치지 않음)", arguments: [(600.0, 1200.0), (1200.0, 600.0), (1000.0, 1000.5), (1199.9, 600.1), (0.1, 1200.0)])
    func withinBounds(start: Double, end: Double) {
        let levels = DirectEngine.rampLevels(from: start, to: end)
        #expect(levels.allSatisfy { min(start, end) <= $0 && $0 <= max(start, end) })
    }
}

@MainActor
@Suite("D 엔진 램프 (8ms × 32, 램프 중 다시 시작)")
struct DirectRampEngineTests {
    /// 쓰기 기록을 처음 상태(가짜 프레임버퍼 600/600)부터 다시 재생하며 "쓴 레벨 ≤ 쓴 cap"과 상한을 확인한다.
    func expectInvariants(_ h: DirectHarness, sourceLocation: SourceLocation = #_sourceLocation) {
        var level = 600.0, cap = 600.0
        for write in h.framebuffer.writes {
            if write.key == .level { level = write.nits } else { cap = write.nits }
            #expect(level <= cap + 1e-9, "레벨 \(level) > cap \(cap)", sourceLocation: sourceLocation)
            #expect(level <= DirectEngine.levelLimitNits && cap <= DirectEngine.levelLimitNits, sourceLocation: sourceLocation)
        }
    }

    func levelWrites(_ h: DirectHarness, from index: Int = 0) -> [Double] {
        h.framebuffer.writes.dropFirst(index).filter { $0.key == .level }.map(\.nits)
    }

    /// probe → apply → 스냅숏. 램프의 첫 단계까지 쓰고 멈춘다.
    func start(_ h: DirectHarness, _ target: Double) async throws {
        #expect(await h.engine.probe() == .available)
        try h.engine.apply(targetNits: target)
        h.push()
    }

    func turnedOffOrOverwritten(_ events: [DirectEngineEvent]) -> Bool {
        events.contains {
            switch $0 {
            case .turnedOff, .overwritten: true
            default: false
            }
        }
    }

    @Test("단계 간격은 8ms이고, 한 램프가 32번 쓰고 끝난다")
    func stepInterval() async throws {
        #expect(DirectEngine.rampStepInterval == .milliseconds(8))
        let h = DirectHarness()
        try await start(h, 1000)
        #expect(levelWrites(h).count == 1)  // 첫 단계는 바로
        for done in 1..<32 {
            h.system.advance(.milliseconds(7))
            #expect(levelWrites(h).count == done, "7ms 뒤에는 아직 다음 단계가 아니다")
            h.system.advance(.milliseconds(1))
            #expect(levelWrites(h).count == done + 1)
        }
        #expect(h.system.pendingWork == 0)
        h.system.advance(.milliseconds(300))
        #expect(levelWrites(h).count == 32)
        #expect(h.framebuffer.level == 1200)
        expectInvariants(h)
    }

    @Test("램프 중 apply로 목표가 바뀌면 남은 예약을 취소하고, 마지막으로 쓴 레벨에서 새 램프를 바로 시작한다")
    func restartOnNewTarget() async throws {
        let h = DirectHarness()
        try await start(h, 1000)
        h.system.advance(.milliseconds(80))  // 11단계까지 썼다
        let last = h.framebuffer.level
        #expect(last > 600 && last < 1200)
        let before = h.framebuffer.writes.count

        try h.engine.apply(targetNits: 650)  // 레벨 780. 다음 스냅숏을 기다리지 않는다
        let first = try #require(levelWrites(h, from: before).first)
        #expect(h.framebuffer.writes.count == before + 1)
        #expect(first < last && first > 780, "마지막으로 쓴 레벨 \(last)에서 780으로 내려가는 첫 단계")
        #expect(h.system.pendingWork == 1, "옛 램프의 예약은 취소되고 새 램프의 예약만 남는다")

        h.system.advance(.milliseconds(300))
        let after = h.framebuffer.writes.dropFirst(before)
        #expect(after.allSatisfy { $0.key == .level })
        #expect(after.count == 32)
        #expect(h.framebuffer.level == 780)
        expectInvariants(h)
        #expect(!turnedOffOrOverwritten(h.events))
    }

    @Test("마지막으로 쓴 레벨이 옛 램프 앞 값과 같아도 새 목표로 다시 시작한다(written을 쓰면 틀린다)")
    func restartBackToWrittenLevel() async throws {
        let h = DirectHarness()
        try await start(h, 750)  // 레벨 900
        h.system.advance(.milliseconds(300))
        try h.engine.apply(targetNits: 1000)  // 램프 시작, written은 아직 900
        h.system.advance(.milliseconds(80))
        try h.engine.apply(targetNits: 750)  // 다시 900으로 — written과 같은 값
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 900)
        #expect(h.system.pendingWork == 0)
        expectInvariants(h)
    }

    @Test("같은 목표로 다시 apply하면 램프가 그대로 이어진다")
    func sameTargetKeepsRamp() async throws {
        let h = DirectHarness()
        try await start(h, 1000)
        h.system.advance(.milliseconds(40))
        let before = h.framebuffer.writes.count
        try h.engine.apply(targetNits: 1000)
        try h.engine.apply(targetNits: 999.5)  // 허용 오차(1nit) 안
        #expect(h.framebuffer.writes.count == before)
        #expect(h.system.pendingWork == 1)
        h.system.advance(.milliseconds(300))
        #expect(levelWrites(h).count == 32)  // 처음 램프 하나가 그대로 끝났다
        #expect(h.framebuffer.level == 1200)
    }

    @Test("누르고 있기: 33ms마다 목표가 한 칸씩 올라도 레벨이 멈추지 않고 이어지며 마지막 목표에 정확히 닿는다")
    func holdingKey() async throws {
        let h = DirectHarness()
        try await start(h, 550)
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 660)
        let before = h.framebuffer.writes.count

        var writeTimes: [Int] = []  // 쓰기가 늘어난 ms
        var seen = before
        var now = 0
        func sample() {
            if h.framebuffer.writes.count > seen { writeTimes.append(now) }
            seen = h.framebuffer.writes.count
        }
        for press in 1...7 {
            try h.engine.apply(targetNits: 550 + 50 * Double(press))
            sample()
            for _ in 0..<33 {
                h.system.advance(.milliseconds(1))
                now += 1
                sample()
            }
        }
        // 누르는 동안 쓰기 사이는 최대 9ms다. 50ms 멈춤이 없다.
        let gaps = zip(writeTimes, writeTimes.dropFirst()).map { $1 - $0 }
        #expect(gaps.max().map { $0 <= 10 } == true, "가장 긴 간격 \(gaps.max() ?? -1)ms")
        let levels = levelWrites(h, from: before)
        #expect(zip(levels, levels.dropFirst()).allSatisfy { $0 <= $1 }, "올리는 동안 레벨이 내려가지 않는다")

        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 900 * 1.2)
        #expect(h.system.pendingWork == 0)
        expectInvariants(h)
        #expect(!turnedOffOrOverwritten(h.events))
    }

    @Test("다시 시작이 여러 번 섞이고 cap이 오르내려도 모든 쓰기에서 레벨 ≤ cap이고 둘 다 상한 이하다")
    func invariantsAcrossRestarts() async throws {
        let h = DirectHarness()
        try await start(h, 1000)
        let plan: [(target: Double, cap: Double, wait: Int)] = [
            (700, 1600, 20), (1000, 1600, 45), (600, 900, 30), (900, 1600, 60), (520, 1000, 15),
            (1000, 1600, 100), (800, 1100, 40), (1000, 1600, 25), (560, 1600, 300),
        ]
        for step in plan {
            h.brightnessCap = step.cap
            h.push()  // 램프 중이면 값만 갱신하고, 끝난 뒤면 스스로 맞춘다
            try h.engine.apply(targetNits: step.target)
            h.system.advance(.milliseconds(step.wait))
        }
        h.system.advance(.milliseconds(500))
        expectInvariants(h)
        #expect(!turnedOffOrOverwritten(h.events))
        #expect(h.system.pendingWork == 0)
        #expect(h.framebuffer.level == 560 * 1.2)
        #expect(h.framebuffer.cap == 1200)
    }

    @Test("cap을 낮추는 목표로 다시 시작할 때는 레벨을 먼저 내리고 cap은 끝에 쓴다")
    func restartLoweringCap() async throws {
        let h = DirectHarness()
        try await start(h, 600)
        h.system.advance(.milliseconds(300))  // 레벨 720, cap 1200
        try h.engine.apply(targetNits: 1000)
        h.system.advance(.milliseconds(150))  // 레벨은 900보다 높은 곳까지 갔다
        #expect(h.framebuffer.level > 1000)
        h.brightnessCap = 900
        h.push()  // 램프 중이라 값만 갱신
        let before = h.framebuffer.writes.count

        try h.engine.apply(targetNits: 900)  // 레벨 1080 → cap 900으로 제한
        #expect(h.framebuffer.writes.dropFirst(before).allSatisfy { $0.key == .level })
        h.system.advance(.milliseconds(100))
        #expect(h.framebuffer.cap == 1200, "레벨이 아직 내려가는 중이라 cap은 그대로")
        h.system.advance(.milliseconds(300))
        let after = Array(h.framebuffer.writes.dropFirst(before))
        #expect(after.last?.key == .cap)
        #expect(after.last?.nits == 900)
        #expect(after.dropLast().allSatisfy { $0.key == .level })
        #expect(h.framebuffer.level == 900 && h.framebuffer.cap == 900)
        expectInvariants(h)
    }

    @Test("쓰여 있는 cap이 새 레벨보다 낮으면 cap을 먼저 올리고 레벨을 올린다(레벨 ≤ cap)")
    func raisesCapBeforeLevel() async throws {
        let h = DirectHarness()
        h.brightnessCap = 900
        try await start(h, 1000)
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 900 && h.framebuffer.cap == 900)

        h.brightnessCap = 1600
        h.push()
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 1200 && h.framebuffer.cap == 1200)
        expectInvariants(h)
    }

    @Test("램프 중·다시 시작 중에 reset()하면 남은 단계를 쓰지 않고 예약이 남지 않는다")
    func resetDuringRestart() async throws {
        let h = DirectHarness()
        h.slider.onSet = { [unowned h] value in
            if value == 1 { h.framebuffer.level = 600; h.framebuffer.cap = 600 }
        }
        try await start(h, 1000)
        h.system.advance(.milliseconds(60))
        try h.engine.apply(targetNits: 700)  // 다시 시작
        h.system.advance(.milliseconds(24))
        let written = h.framebuffer.writes.count
        h.engine.reset()
        h.finishWiggle()  // reset이 시작하는 흔들기(P5)가 끝날 때까지
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.writes.count == written)
        #expect(h.system.pendingWork == 0)

        // 다시 시작과 같은 순간(같은 틱)에 부르는 경우
        try h.engine.apply(targetNits: 1000)
        h.push()
        try h.engine.apply(targetNits: 800)
        h.engine.reset()
        h.finishWiggle()
        h.system.advance(.milliseconds(300))
        #expect(h.system.pendingWork == 0)
    }

    @Test("불일치 스냅숏 하나로는 apply를 여러 번 불러도 한 번만 센다. 옛 램프는 그대로 끝나고, 서로 다른 스냅숏 3번째에 끈다 (D2 ①, #95)")
    func mismatchCountedOncePerSnapshot() async throws {
        let h = DirectHarness()
        try await start(h, 1000)
        h.system.advance(.milliseconds(40))
        h.cbdHeadroom = 1.3  // NSScreen 1.2와 1%를 넘게 다르다
        h.push()  // 램프 중이라 값만 갱신한다

        // 누르고 있기: 같은 스냅숏으로 서로 다른 목표를 5번
        for target in [900.0, 800, 700, 600, 550] {
            try h.engine.apply(targetNits: target)
            h.system.advance(.milliseconds(33))
        }
        #expect(!turnedOffOrOverwritten(h.events), "스냅숏 하나는 1번이다")
        #expect(h.system.source.isRunning)

        h.system.advance(.milliseconds(300))
        #expect(levelWrites(h).count == 32, "옛 램프(목표 1000)가 다시 시작 없이 그대로 끝났다")
        #expect(h.framebuffer.level == 1200)
        #expect(h.system.pendingWork == 0)
        expectInvariants(h)

        // 서로 다른 스냅숏으로는 센다: 위의 apply가 1번, 이 둘이 2·3번째
        h.system.advance(.milliseconds(250))
        h.push()
        #expect(!turnedOffOrOverwritten(h.events))
        h.system.advance(.milliseconds(250))
        h.push()
        #expect(h.events.last == .turnedOff(.headroomMismatch))
    }

    @Test("불일치 뒤 일치하는 스냅숏이 오면 셈이 처음부터다")
    func matchResetsCount() async throws {
        let h = DirectHarness()
        h.cbdHeadroom = 1.3
        _ = await h.engine.probe()
        try h.engine.apply(targetNits: 1000)
        h.push()  // 불일치 1번째
        h.system.advance(.milliseconds(250))
        h.push()  // 2번째
        #expect(h.framebuffer.writes.isEmpty)

        h.cbdHeadroom = 1.2
        h.system.advance(.milliseconds(250))
        h.push()  // 일치: 셈이 0으로 돌아가고 램프가 시작한다
        h.system.advance(.milliseconds(300))
        #expect(h.framebuffer.level == 1200)

        // 다시 불일치. 셈이 0이 아니었다면 apply의 1번째에서 이미 3번째라 꺼진다.
        h.cbdHeadroom = 1.3
        h.system.advance(.milliseconds(250))
        h.push()  // 목표 그대로라 쓸 것이 없고 세지 않는다
        try h.engine.apply(targetNits: 750)  // 불일치 1번째
        #expect(!turnedOffOrOverwritten(h.events))
        h.system.advance(.milliseconds(250))
        h.push()  // 2번째
        #expect(!turnedOffOrOverwritten(h.events))
        h.system.advance(.milliseconds(250))
        h.push()  // 3번째
        #expect(h.events.last == .turnedOff(.headroomMismatch))
    }
}
