import BoostEngines
import Foundation
import LabSupport
import SystemBridge
import Testing
@testable import direct_lab

/// 실제 기기의 B(슬라이더 1.0): 39321596 / 65536 = 599.99993896 (첫 실행 20261130-020138)
private let measuredB: Double = 599.9999389648438

/// release-check 순수 함수(지시서 §7): 인자 풀이, 1.2배 낮추기, 시작 확인, 판정, 기록 줄
@Suite("direct-lab release-check 규칙과 판정")
struct ReleaseCheckRulesTests {
    // MARK: 인자 풀이

    @Test("release-check 인자: 기본 3바퀴, --rounds 1–10, --out")
    func parsing() {
        #expect(DirectInvocation.parse(["release-check"]) == .success(.releaseCheck(ReleaseCheckOptions(rounds: 3, outputFolder: nil))))
        #expect(DirectInvocation.parse(["release-check", "--rounds", "1"]) == .success(.releaseCheck(ReleaseCheckOptions(rounds: 1))))
        #expect(DirectInvocation.parse(["release-check", "--rounds", "10", "--out", "/tmp/x"])
            == .success(.releaseCheck(ReleaseCheckOptions(rounds: 10, outputFolder: "/tmp/x"))))
        #expect(DirectInvocation.parse(["release-check", "--out", "~/a", "--rounds", "5"])
            == .success(.releaseCheck(ReleaseCheckOptions(rounds: 5, outputFolder: "~/a"))))
        #expect(DirectInvocation.parse(["release-check", "--help"]) == .success(.help))
    }

    @Test("release-check 인자 거부", arguments: [
        ["release-check", "--rounds", "0"],
        ["release-check", "--rounds", "11"],
        ["release-check", "--rounds", "a"],
        ["release-check", "--rounds"],
        ["release-check", "--out"],
        ["release-check", "--rounds", "2", "--rounds", "3"],
        ["release-check", "--foo", "x"],
        ["release-check", "3"],
        ["release-check", "--stage", "3"],
        ["release-check", "--rounds", "2", "--stage", "3"],
        ["--stage", "3", "release-check"],
    ])
    func parsingRejects(arguments: [String]) {
        guard case .failure = DirectInvocation.parse(arguments) else {
            Issue.record("거부해야 한다: \(arguments)")
            return
        }
    }

    @Test("--stage를 같이 주면 단계 ③ 고정이라는 오류")
    func stageError() {
        guard case .failure(let error) = DirectInvocation.parse(["release-check", "--stage", "3"]) else {
            Issue.record("거부해야 한다")
            return
        }
        #expect(error.description.contains("--stage"))
    }

    @Test("기본 기록 폴더는 ~/bright-data/direct-lab/release-check-<시각>/")
    func defaultFolder() {
        let home = URL(fileURLWithPath: "/Users/me", isDirectory: true)
        let folder = ReleaseCheckPlan.defaultFolder(home: home, now: Date(timeIntervalSince1970: 0))
        #expect(folder.path.hasPrefix("/Users/me/bright-data/direct-lab/release-check-"))
        #expect(folder.lastPathComponent.count == "release-check-yyyyMMdd-HHmmss".count)
    }

    @Test("예상 시간: 3바퀴, 앱 켜짐이면 1분 안팎")
    func estimate() {
        let seconds = ReleaseCheckPlan.estimatedSeconds(rounds: 3, appRunning: true)
        #expect((45...75).contains(seconds))
        #expect(ReleaseCheckPlan.estimatedSeconds(rounds: 1, appRunning: false) < seconds)
    }

    // MARK: 1.2배와 낮추기

    @Test("B가 600·600이면 cap 720, level 720(낮춤 없음)")
    func plainTargets() {
        #expect(ReleaseCheckPlan.boostTargets(level: 600, cap: 600, displayBrightnessCap: 1600)
            == .success(BoostTargets(cap: 720, level: 720, notes: [])))
    }

    @Test("1.2배가 규칙에 걸리면 규칙 안의 가장 큰 값으로 낮춘다", arguments: [
        // (level, cap, DisplayBrightnessCap, cap 목표, level 목표)
        (600.0, 700.0, 800.0, 800.0, 720.0),     // cap: DisplayBrightnessCap
        (850.0, 900.0, 1600.0, 1000.0, 1000.0),  // 둘 다 1000
        (600.0, 600.0, 650.0, 650.0, 650.0),     // level: 새 cap 이하
    ])
    func clampedTargets(level: Double, cap: Double, limit: Double, capTarget: Double, levelTarget: Double) throws {
        let targets = try ReleaseCheckPlan.boostTargets(level: level, cap: cap, displayBrightnessCap: limit).get()
        #expect(targets.cap == capTarget)
        #expect(targets.level == levelTarget)
        #expect(!targets.notes.isEmpty)
        // 낮춘 값도 단계 ③ 규칙을 통과한다.
        let capContext = WriteContext(stage: .three, originalLevel: level, originalCap: cap, currentCap: cap, displayBrightnessCap: limit)
        #expect(throws: Never.self) { try DirectWriteRules.validate(key: .cap, nits: targets.cap, in: capContext) }
        let levelContext = WriteContext(stage: .three, originalLevel: level, originalCap: cap, currentCap: targets.cap, displayBrightnessCap: limit)
        #expect(throws: Never.self) { try DirectWriteRules.validate(key: .level, nits: targets.level, in: levelContext) }
    }

    @Test("목표는 16.16 눈금으로 내림하고, 다시 읽은 값으로 검사해도 규칙을 통과한다", arguments: [
        // (level, cap, DisplayBrightnessCap): 실제 B(599.99993896), 눈금 위 다른 값들, ±25%·1000·DisplayBrightnessCap 경계 근처
        (measuredB, measuredB, 1600.0),
        (511.7359313964844, measuredB, 1600.0),
        (511.7359313964844, 511.7359313964844, 1600.0),
        (measuredB, measuredB, 650.3),
        (830.0000152587891, 840.0000152587891, 1600.0),
        (measuredB, measuredB, measuredB * 1.2),
    ] as [(Double, Double, Double)])
    func fixedPointTargets(level: Double, cap: Double, limit: Double) throws {
        let targets = try ReleaseCheckPlan.boostTargets(level: level, cap: cap, displayBrightnessCap: limit).get()
        let grid = FakeFramebuffer.fixedPoint
        #expect(grid(targets.cap) == targets.cap)
        #expect(grid(targets.level) == targets.level)
        #expect(targets.level <= targets.cap)
        // 쓴 뒤 다시 읽은(16.16) cap으로 level을 검사한다. 세션과 같은 순서다.
        let capContext = WriteContext(stage: .three, originalLevel: level, originalCap: cap, currentCap: cap, displayBrightnessCap: limit)
        #expect(throws: Never.self) { try DirectWriteRules.validate(key: .cap, nits: targets.cap, in: capContext) }
        let levelContext = WriteContext(stage: .three, originalLevel: level, originalCap: cap, currentCap: grid(targets.cap), displayBrightnessCap: limit)
        #expect(throws: Never.self) { try DirectWriteRules.validate(key: .level, nits: targets.level, in: levelContext) }
        // write_back: level → B.level(지금 cap은 부스트 cap), cap → B.cap
        let backLevel = WriteContext(stage: .three, originalLevel: level, originalCap: cap, currentCap: grid(targets.cap), displayBrightnessCap: limit)
        #expect(throws: Never.self) { try DirectWriteRules.validate(key: .level, nits: level, in: backLevel) }
        #expect(throws: Never.self) { try DirectWriteRules.validate(key: .cap, nits: cap, in: capContext) }
    }

    @Test("눈금 내림: 눈금 위 값은 그대로, 아니면 바로 아래 눈금")
    func floorGrid() {
        #expect(ReleaseCheckPlan.floorToFixedPoint(720) == 720)
        #expect(ReleaseCheckPlan.floorToFixedPoint(599.9999389648438) == 599.9999389648438)
        let raw = measuredB * 1.2
        let floored = ReleaseCheckPlan.floorToFixedPoint(raw)
        #expect(floored <= raw)
        #expect(raw - floored < 1.0 / 65536)
        #expect(FakeFramebuffer.fixedPoint(floored) == floored)
    }

    @Test("규칙 안에서 올릴 수 없으면 실패")
    func noRoom() {
        guard case .failure(.noRoom(.cap, _, _)) = ReleaseCheckPlan.boostTargets(level: 600, cap: 600, displayBrightnessCap: 550) else {
            Issue.record("cap 실패여야 한다")
            return
        }
        guard case .failure(.noRoom(.level, _, _)) = ReleaseCheckPlan.boostTargets(level: 1000, cap: 900, displayBrightnessCap: 1600) else {
            Issue.record("level 실패여야 한다")
            return
        }
    }

    // MARK: 시작 확인

    @Test("자동 밝기가 켜져 있으면 끝내고, 못 읽으면 경고만, DisplayBrightnessCap이 없으면 끝낸다")
    func startupCheck() {
        let on = ReleaseStartupCheck.evaluate(.success(CoreBrightnessStatus(displayBrightnessCap: 1600, autoBrightnessEnabled: true)))
        guard case .failure(let failure) = on else {
            Issue.record("자동 밝기 켜짐은 실패여야 한다")
            return
        }
        #expect(failure.description.contains("자동 밝기를 꺼 주세요"))
        #expect(ReleaseStartupCheck.evaluate(.success(CoreBrightnessStatus(displayBrightnessCap: 1600, autoBrightnessEnabled: false)))
            == .success(.init(displayBrightnessCap: 1600, warnings: [])))
        guard case .success(let unknown) = ReleaseStartupCheck.evaluate(.success(CoreBrightnessStatus(displayBrightnessCap: 1600))) else {
            Issue.record("못 읽으면 진행해야 한다")
            return
        }
        #expect(unknown.warnings.count == 1)
        guard case .failure = ReleaseStartupCheck.evaluate(.success(CoreBrightnessStatus(autoBrightnessEnabled: false))) else {
            Issue.record("DisplayBrightnessCap이 없으면 실패여야 한다")
            return
        }
        guard case .failure = ReleaseStartupCheck.evaluate(.failure(.toolFailed("x"))) else {
            Issue.record("읽기 실패는 실패여야 한다")
            return
        }
    }

    // MARK: 판정 (가짜 곡선)

    /// macOS 램프 흉내: `delay` 뒤 15ms에 시작해 8ms마다 한 단계씩 `from` → `to`(32단계), 4ms마다 읽음, 1초까지
    private func ramp(from: Double, to: Double, delay: TimeInterval = 0, firstStep: Double? = nil, end: Double? = nil, cap: Double = 600) -> RampTrace {
        var points: [TracePoint] = []
        let start = delay + 0.015
        for index in 1...250 {
            let t = Double(index) * 0.004
            var level = from
            if t >= start {
                let step = min(Int((t - start) / 0.008) + 1, 32)
                level = from + (to - from) * Double(step) / 32
                if step == 1, let firstStep { level = firstStep }
            }
            if index == 250, let end { level = end }
            points.append(TracePoint(t: t, level: level, cap: cap))
        }
        return RampTrace(start: LevelCap(level: from, cap: cap), points: points)
    }

    private let baseline = ReleaseBaseline(level: 600, cap: 600, slider: 1, scale: 65946)

    /// macOS 내림 진행률 흉내(`brightness-ramp.md` §8 표): 첫 변화 뒤 8ms마다 .20 .45 .62 .77 .88 .94 .98 .99 1.00. 초반이 가파르다.
    /// `bump`는 첫 변화 100–140ms 구간에만 level을 그만큼 올렸다가 되돌린다(끝 값은 그대로).
    private func macRamp(from: Double, to: Double, delay: TimeInterval = 0, bump: Double = 0, unchanged: Bool = false, cap: Double = 600) -> RampTrace {
        let progress = [0.20, 0.45, 0.62, 0.77, 0.88, 0.94, 0.98, 0.99, 1.00]
        var points: [TracePoint] = []
        let start = delay + 0.015
        for index in 1...250 {
            let t = Double(index) * 0.004
            var level = from
            if !unchanged, t >= start {
                level = from + (to - from) * progress[min(Int((t - start) / 0.008), progress.count - 1)]
                if bump != 0, t >= start + 0.1, t < start + 0.14 { level += bump }
            }
            points.append(TracePoint(t: t, level: level, cap: cap))
        }
        return RampTrace(start: LevelCap(level: from, cap: cap), points: points)
    }

    private func record(
        round: Int = 1, controlDown: RampTrace? = nil, controlUp: RampTrace? = nil,
        testDown: RampTrace? = nil, testUp: RampTrace? = nil, hold: [TracePoint]? = nil, end: EndState? = nil
    ) -> RoundRecord {
        RoundRecord(
            round: round,
            controlDown: controlDown ?? ramp(from: 600, to: 560), controlUp: controlUp ?? ramp(from: 560, to: 600),
            hold: hold ?? (0..<60).map { TracePoint(t: Double($0) * 0.05, level: 600, cap: 600) },
            testDown: testDown ?? ramp(from: 600, to: 560), testUp: testUp ?? ramp(from: 560, to: 600),
            end: end ?? EndState(level: 600, cap: 600, scale: 65946)
        )
    }

    private func item(_ verdict: RoundVerdict, _ label: String) -> VerdictItem? {
        verdict.items.first { $0.label == label }
    }

    private func outcome(_ verdict: RoundVerdict, _ label: String) -> ItemOutcome? {
        verdict.items.first { $0.label == label }?.outcome
    }

    @Test("같은 곡선이면 ②–⑥ 모두 같음, 결론은 가 확인")
    func sameCurves() {
        let verdict = ReleaseVerdict.judge(record(), baseline: baseline)
        #expect(verdict.differences.isEmpty)
        #expect(verdict.items.count == 10)  // ① + 내림 4 + 올림 4 + ⑥
        #expect(outcome(verdict, "① 써 둔 값 유지") == .info)
        #expect(verdict.items[0].detail.hasPrefix("유지"))
        #expect(ReleaseVerdict.conclusion([verdict], requestedRounds: 1, stopped: nil) == ReleaseVerdict.confirmed)
    }

    @Test("첫 변화 값이 3nit 넘게 다르면 ② 다름")
    func firstChangeDiffers() {
        let verdict = ReleaseVerdict.judge(record(testDown: ramp(from: 600, to: 560, firstStep: 590)), baseline: baseline)
        #expect(ReleaseVerdict.firstChange(ramp(from: 600, to: 560, firstStep: 590)) == 590)
        #expect(ReleaseVerdict.firstChange(ramp(from: 600, to: 560)) == 598.75)
        #expect(outcome(verdict, "② 내림 첫 변화") == .different)
        #expect(outcome(verdict, "④ 내림 끝 값") == .same)
        #expect(ReleaseVerdict.conclusion([verdict], requestedRounds: 1, stopped: nil).hasPrefix("다름: 바퀴 1 ② 내림 첫 변화"))
    }

    @Test("끝 값이 1nit 넘게 다르면 ④ 다름")
    func endDiffers() {
        let verdict = ReleaseVerdict.judge(record(testDown: ramp(from: 600, to: 560, end: 558)), baseline: baseline)
        #expect(outcome(verdict, "④ 내림 끝 값") == .different)
        #expect(outcome(verdict, "② 내림 첫 변화") == .same)
    }

    @Test("test가 50ms 늦게 시작해도 모양이 같으면 ③ 같음, 시작 지연은 정보로 적고 결론은 가 확인")
    func delayedStartIsInfo() {
        let verdict = ReleaseVerdict.judge(
            record(controlDown: macRamp(from: 600, to: 560), testDown: macRamp(from: 600, to: 560, delay: 0.05)), baseline: baseline
        )
        #expect(outcome(verdict, "③ 내림 곡선") == .same)
        #expect(outcome(verdict, "② 내림 첫 변화") == .same)
        #expect(outcome(verdict, "④ 내림 끝 값") == .same)
        let delay = item(verdict, "③ 내림 시작 지연")
        #expect(delay?.outcome == .info)
        #expect(delay?.detail == "test 68ms / control 16ms, 차이 52ms")
        #expect(verdict.differences.isEmpty)
        #expect(ReleaseVerdict.conclusion([verdict], requestedRounds: 1, stopped: nil) == ReleaseVerdict.confirmed)
    }

    @Test("첫 변화 뒤 모양이 다르면(100ms 지점 10nit, control 흔들림 없음) ③ 다름")
    func shapeDiffers() {
        let verdict = ReleaseVerdict.judge(
            record(controlDown: macRamp(from: 600, to: 560), testDown: macRamp(from: 600, to: 560, delay: 0.05, bump: 10)), baseline: baseline
        )
        #expect(outcome(verdict, "③ 내림 곡선") == .different)
        #expect(item(verdict, "③ 내림 곡선")?.detail.contains("기준 5.00nit") == true)
        #expect(outcome(verdict, "④ 내림 끝 값") == .same)
        #expect(ReleaseVerdict.conclusion([verdict], requestedRounds: 1, stopped: nil).contains("③ 내림 곡선"))
    }

    @Test("5nit 안의 모양 차이(4nit)는 같음")
    func smallShapeDifference() {
        let verdict = ReleaseVerdict.judge(record(controlDown: macRamp(from: 600, to: 560), testDown: macRamp(from: 600, to: 560, bump: 4)), baseline: baseline)
        #expect(outcome(verdict, "③ 내림 곡선") == .same)
    }

    /// 3바퀴 기록: 2바퀴째 control이 100–140ms 구간에 `jitter`nit 어긋난다. 1바퀴째 test가 `testBump`nit 어긋난다.
    private func threeRounds(jitter: Double, testBump: Double, up: Bool) -> [RoundRecord] {
        func trace(_ bump: Double) -> RampTrace { up ? macRamp(from: 560, to: 600, bump: bump) : macRamp(from: 600, to: 560, bump: bump) }
        func make(_ round: Int, controlBump: Double, testBump: Double) -> RoundRecord {
            up
                ? record(round: round, controlUp: trace(controlBump), testUp: trace(testBump))
                : record(round: round, controlDown: trace(controlBump), testDown: trace(testBump))
        }
        return [make(1, controlBump: 0, testBump: testBump), make(2, controlBump: jitter, testBump: 0), make(3, controlBump: 0, testBump: 0)]
    }

    @Test("control끼리 흔들림이 12nit이면 기준도 12nit: 11nit 차이는 같음, 13nit는 다름 (내림·올림)", arguments: [false, true])
    func jitterTolerance(up: Bool) {
        let curve = up ? "⑤ 올림 곡선" : "③ 내림 곡선"
        let within = threeRounds(jitter: 12, testBump: 11, up: up)
        let jitter = ReleaseVerdict.controlJitter(within)
        #expect(abs((up ? jitter.up : jitter.down)! - 12) < 1e-6)
        #expect((up ? jitter.down : jitter.up)! < 1e-6)  // 반대 방향 control은 흔들림 없음
        let same = ReleaseVerdict.judge(within[0], baseline: baseline, jitter: jitter)
        #expect(outcome(same, curve) == .same)
        #expect(item(same, curve)?.detail.contains("control끼리 최대 12.00nit") == true)
        #expect(same.differences.isEmpty)

        let beyond = threeRounds(jitter: 12, testBump: 13, up: up)
        let different = ReleaseVerdict.judge(beyond[0], baseline: baseline, jitter: ReleaseVerdict.controlJitter(beyond))
        #expect(outcome(different, curve) == .different)
        #expect(item(different, curve)?.detail.contains("control끼리 최대 12.00nit") == true)
    }

    @Test("control끼리 흔들림이 5nit 이하면 기준은 5nit")
    func smallJitterKeepsFloor() {
        let rounds = threeRounds(jitter: 3, testBump: 0, up: false)
        let verdict = ReleaseVerdict.judge(rounds[0], baseline: baseline, jitter: ReleaseVerdict.controlJitter(rounds))
        #expect(item(verdict, "③ 내림 곡선")?.detail.contains("기준 5.00nit") == true)
        #expect(ReleaseVerdict.curveTolerance(jitter: 3) == CurveTolerance(nits: 5, source: "5.00nit"))
        #expect(ReleaseVerdict.curveTolerance(jitter: nil).nits == 5)
    }

    @Test("1바퀴 기록은 짝이 없어 흔들림을 구하지 않고 기준 5nit, 요약에 1바퀴라 구하지 않음")
    func singleRound() {
        let only = record(controlDown: macRamp(from: 600, to: 560), testDown: macRamp(from: 600, to: 560, bump: 4))
        #expect(ReleaseVerdict.controlJitter([only]) == .none)
        let report = ReleaseReport(
            requestedRounds: 1, baseline: baseline, targets: nil, records: [only], notes: [], restoreNotes: [], ending: "끝", stopped: nil
        ).render()
        #expect(report.contains("control끼리 흔들림(곡선 기준에 쓴 값): 내림 1바퀴라 구하지 않음, 올림 1바퀴라 구하지 않음"))
        #expect(report.contains("기준 5.00nit"))
        #expect(report.contains("결론: \(ReleaseVerdict.confirmed)"))
    }

    @Test("요약에 실행 전체의 control끼리 흔들림(내림·올림 따로)과 새 ③ 설명을 적는다")
    func reportShowsJitter() {
        let rounds = threeRounds(jitter: 12, testBump: 0, up: false)
        let report = ReleaseReport(
            requestedRounds: 3, baseline: baseline, targets: nil, records: rounds, notes: [], restoreNotes: [], ending: "끝", stopped: nil
        ).render()
        #expect(report.contains("control끼리 흔들림(곡선 기준에 쓴 값): 내림 최대 12.00nit, 올림 최대 0.00nit"))
        #expect(report.contains("③ 곡선: 첫 변화 시각에 맞춘 최대 차이(0–400ms, level·cap), 기준 max(5nit, control끼리 최대 차이)"))
        #expect(report.contains("③ 내림 시작 지연"))
        #expect(report.contains("결론: \(ReleaseVerdict.confirmed)"))
    }

    @Test("한쪽만 안 바뀌면 ② 다름, 곡선은 부른 시각 기준으로 비교한다", arguments: [false, true])
    func oneSideUnchanged(testUnchanged: Bool) {
        let still = macRamp(from: 600, to: 560, unchanged: true)
        let moving = macRamp(from: 600, to: 560)
        let verdict = ReleaseVerdict.judge(
            record(controlDown: testUnchanged ? moving : still, testDown: testUnchanged ? still : moving), baseline: baseline
        )
        #expect(outcome(verdict, "② 내림 첫 변화") == .different)
        #expect(outcome(verdict, "③ 내림 곡선") == .different)
        #expect(item(verdict, "③ 내림 곡선")?.detail.contains("부른 시각부터(첫 변화 없음)") == true)
        #expect(item(verdict, "③ 내림 시작 지연")?.outcome == .info)
        #expect(item(verdict, "③ 내림 시작 지연")?.detail.contains("안 바뀜") == true)
    }

    @Test("둘 다 안 바뀌면 첫 변화·곡선 같음, 시작 지연은 둘 다 안 바뀜")
    func bothUnchanged() {
        let still = macRamp(from: 600, to: 560, unchanged: true)
        let verdict = ReleaseVerdict.judge(record(controlDown: still, testDown: still), baseline: baseline)
        #expect(outcome(verdict, "② 내림 첫 변화") == .same)
        #expect(outcome(verdict, "③ 내림 곡선") == .same)
        #expect(item(verdict, "③ 내림 시작 지연")?.detail == "둘 다 안 바뀜")
    }

    @Test("올림(⑤)에도 같은 판정: 늦게 시작은 같음+정보, 모양이 다르면 다름")
    func upItems() {
        let late = ReleaseVerdict.judge(
            record(controlUp: macRamp(from: 560, to: 600), testUp: macRamp(from: 560, to: 600, delay: 0.05)), baseline: baseline
        )
        #expect(outcome(late, "⑤ 올림 곡선") == .same)
        #expect(item(late, "⑤ 올림 시작 지연")?.outcome == .info)
        #expect(item(late, "⑤ 올림 시작 지연")?.detail == "test 68ms / control 16ms, 차이 52ms")
        #expect(late.differences.isEmpty)

        let shape = ReleaseVerdict.judge(record(controlUp: macRamp(from: 560, to: 600), testUp: macRamp(from: 560, to: 600, delay: 0.05, bump: 10)), baseline: baseline)
        #expect(outcome(shape, "⑤ 올림 곡선") == .different)
        #expect(outcome(shape, "③ 내림 곡선") == .same)
    }

    @Test("첫 변화에 맞추기: 맞춘 곡선은 첫 변화가 0초, 안 바뀐 곡선은 nil")
    func alignment() throws {
        let trace = macRamp(from: 600, to: 560, delay: 0.05)
        let aligned = try #require(ReleaseVerdict.alignedToFirstChange(trace))
        #expect(abs(try #require(ReleaseVerdict.firstChangeTime(aligned))) < 1e-9)
        #expect(ReleaseVerdict.alignedToFirstChange(macRamp(from: 600, to: 560, unchanged: true)) == nil)
        #expect(ReleaseVerdict.firstChangeTime(macRamp(from: 600, to: 560, unchanged: true)) == nil)
    }

    @Test("⑥ 끝 상태: level·cap 1nit, Brightness_Scale 같은 값(못 읽으면 비교 안 함)")
    func endState() {
        #expect(outcome(ReleaseVerdict.judge(record(end: EndState(level: 600.5, cap: 600, scale: 65946)), baseline: baseline), "⑥ 끝 상태") == .same)
        #expect(outcome(ReleaseVerdict.judge(record(end: EndState(level: 602, cap: 600, scale: 65946)), baseline: baseline), "⑥ 끝 상태") == .different)
        #expect(outcome(ReleaseVerdict.judge(record(end: EndState(level: 600, cap: 600, scale: 65959)), baseline: baseline), "⑥ 끝 상태") == .different)
        let unread = ReleaseVerdict.judge(record(end: EndState(level: 600, cap: 600, scale: nil)), baseline: baseline)
        #expect(outcome(unread, "⑥ 끝 상태") == .same)
        #expect(unread.items.last?.detail.contains("비교 안 함") == true)
    }

    @Test("① hold 중 macOS가 덮어쓰면 정보로만 적고 결론에 넣지 않는다")
    func holdOverwritten() {
        let hold = (0..<60).map { TracePoint(t: Double($0) * 0.05, level: $0 < 30 ? 600 : 577, cap: 600) }
        let verdict = ReleaseVerdict.judge(record(hold: hold), baseline: baseline)
        #expect(verdict.items[0].outcome == .info)
        #expect(verdict.items[0].detail.hasPrefix("macOS가 덮어씀"))
        #expect(verdict.differences.isEmpty)
    }

    @Test("끝까지 못 돌면 판정 못 함")
    func incomplete() {
        let verdict = ReleaseVerdict.judge(record(), baseline: baseline)
        #expect(ReleaseVerdict.conclusion([verdict], requestedRounds: 3, stopped: nil).hasPrefix("판정 못 함: 3바퀴 중 1바퀴"))
        #expect(ReleaseVerdict.conclusion([], requestedRounds: 3, stopped: "⌃⌥⌘B").contains("⌃⌥⌘B"))
    }

    @Test("읽기 간격 통계")
    func gaps() {
        let stats = ReleaseVerdict.samplingGaps([ramp(from: 600, to: 560)])
        #expect(stats?.count == 249)
        #expect(abs((stats?.median ?? 0) - 4) < 1e-9)
        #expect(abs((stats?.max ?? 0) - 4) < 1e-9)
        #expect(ReleaseVerdict.samplingGaps([]) == nil)
    }

    // MARK: 기록 줄

    @Test("samples.csv 줄: 열 순서, 빈 칸, Brightness_Scale 정수 표기")
    func sampleLine() {
        #expect(ReleaseSampleRow.columns == ["t_ms", "wall", "round", "phase", "level", "cap", "slider", "brightness_scale"])
        let formatter = TimestampFormatter(timeZone: TimeZone(identifier: "UTC")!)
        let row = ReleaseSampleRow(
            tMs: 1234.5678, wall: Date(timeIntervalSince1970: 0), round: 2, phase: .testDown,
            level: 562.5, cap: 600, slider: 0.9375, brightnessScale: 65946
        )
        #expect(row.line(formatter: formatter) == "1234.568,1970-01-01T00:00:00.000Z,2,test_down,562.5,600.0,0.9375,65946")
        let empty = ReleaseSampleRow(tMs: 0, wall: Date(timeIntervalSince1970: 0), round: nil, phase: .baseline,
                                     level: nil, cap: nil, slider: nil, brightnessScale: nil)
        #expect(empty.line(formatter: formatter) == "0.000,1970-01-01T00:00:00.000Z,,baseline,,,,")
    }
}
