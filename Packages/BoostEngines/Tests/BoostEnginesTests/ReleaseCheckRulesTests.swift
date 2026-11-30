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

    // 실제 기록: release-check-20261130-215121 바퀴 1. (부른 뒤 ms, level). cap은 level을 따라 같이 움직인다.
    // 값이 바뀐 점만 적었고 그 사이는 앞 값이 이어진다. 첫 줄은 부르기 전 값이다.
    private let realControlDown: [(Int, Double)] = [
        (0, 599.9999389648438), (22, 593.5869750976562), (30, 580.9536743164062), (46, 574.6621704101562), (54, 568.4880981445312),
        (62, 562.4981689453125), (70, 556.7528076171875), (78, 551.3029174804688), (86, 546.1908569335938), (94, 541.4481811523438),
        (106, 537.0963134765625), (110, 533.1472778320312), (122, 529.6044921875), (130, 526.4623413085938), (138, 523.70947265625),
        (146, 521.3279418945312), (154, 519.2952270507812), (162, 517.58544921875), (170, 516.1695556640625), (178, 515.017578125),
        (186, 514.0991821289062), (194, 513.38330078125), (202, 512.8402709960938), (210, 512.44140625), (222, 512.1599731445312),
        (230, 511.971435546875), (238, 511.85333251953125), (246, 511.7856750488281), (254, 511.7525329589844), (262, 511.7393493652344),
        (270, 511.7362976074219), (277, 511.7359313964844),
    ]
    private let realTestDown: [(Int, Double)] = [
        (0, 599.9999389648438), (23, 597.270263671875), (35, 578.3790283203125), (51, 572.1234130859375), (55, 566.0166625976562),
        (67, 560.1198120117188), (75, 554.4896240234375), (83, 549.17333984375), (91, 544.2086791992188), (99, 539.6234130859375),
        (107, 535.434814453125), (115, 531.65185546875), (123, 528.2737426757812), (131, 525.292236328125), (139, 522.6937255859375),
        (147, 520.4574584960938), (155, 518.5597534179688), (167, 516.973388671875), (175, 515.6688842773438), (183, 514.6163330078125),
        (191, 513.7842407226562), (199, 513.1423950195312), (207, 512.66162109375), (215, 512.313720703125), (223, 512.072998046875),
        (231, 511.91595458984375), (239, 511.8205261230469), (247, 511.76873779296875), (255, 511.74542236328125), (267, 511.7372741699219),
        (275, 511.7359313964844),
    ]
    private let realControlUp: [(Int, Double)] = [
        (0, 511.7359313964844), (14, 513.9918212890625), (30, 522.0341796875), (42, 526.1826171875), (50, 530.3896484375),
        (58, 534.63623046875), (66, 538.9011840820312), (74, 543.162841796875), (82, 547.3992309570312), (90, 551.5880126953125),
        (98, 555.7063598632812), (106, 559.7330322265625), (118, 563.6456909179688), (126, 567.4248046875), (133, 571.0507202148438),
        (142, 574.5053100585938), (150, 577.772216796875), (158, 580.8372802734375), (166, 583.6878051757812), (175, 586.31396484375),
        (182, 588.7070922851562), (190, 590.8615112304688), (202, 592.77490234375), (210, 594.446533203125), (218, 595.878173828125),
        (226, 597.0752563476562), (234, 598.0449829101562), (242, 598.798583984375), (250, 599.3494262695312), (258, 599.7160034179688),
        (266, 599.9210205078125), (274, 599.9955444335938), (282, 599.9999389648438),
    ]
    private let realTestUp: [(Int, Double)] = [
        (0, 511.7359313964844), (19, 515.2450561523438), (35, 523.3468017578125), (47, 527.51611328125), (51, 531.738037109375),
        (63, 535.9925537109375), (70, 540.2590942382812), (78, 544.5152587890625), (87, 548.7385864257812), (95, 552.9072875976562),
        (103, 556.9990844726562), (111, 560.99169921875), (119, 564.8638916015625), (127, 568.5963134765625), (135, 572.1695556640625),
        (147, 575.5662231445312), (155, 578.7703247070312), (163, 581.7683715820312), (170, 584.5484619140625), (179, 587.1008911132812),
        (187, 589.4188842773438), (195, 591.4968872070312), (202, 593.3331298828125), (210, 594.9281005859375), (219, 596.284423828125),
        (227, 597.4080810546875), (235, 598.3075561523438), (242, 598.9949340820312), (255, 599.4853515625), (263, 599.7973022460938),
        (270, 599.9570922851562), (279, 599.9999389648438),
    ]

    /// 값이 바뀐 점(ms, level)에서 곡선을 만든다. `readEvery`ms마다 읽어 1초까지 두고, `delay`ms만큼 늦게 시작한다.
    /// `until`ms에서 기록을 끝내면 끝 값 전에 끝난 곡선이 된다.
    private func trace(_ changes: [(Int, Double)], delay: Int = 0, readEvery: Int = 4, until: Int = 1000) -> RampTrace {
        let start = changes[0].1
        var points: [TracePoint] = []
        for ms in stride(from: readEvery, through: until, by: readEvery) {
            let level = changes.last { $0.0 > 0 && $0.0 + delay <= ms }?.1 ?? start
            points.append(TracePoint(t: Double(ms) / 1000, level: level, cap: level))
        }
        return RampTrace(start: LevelCap(level: start, cap: start), points: points)
    }

    private func flat(_ level: Double) -> RampTrace {
        trace([(0, level)])
    }

    @Test("같은 곡선이면 ②–⑥ 모두 같음, 결론은 가 확인")
    func sameCurves() {
        let verdict = ReleaseVerdict.judge(record(), baseline: baseline)
        #expect(verdict.differences.isEmpty)
        #expect(verdict.items.count == 8)
        #expect(outcome(verdict, "① 써 둔 값 유지") == .info)
        #expect(verdict.items[0].detail.hasPrefix("유지"))
        #expect(outcome(verdict, "③ 내림 곡선") == .same)
        #expect(outcome(verdict, "⑤ 올림 곡선") == .same)
        #expect(item(verdict, "③ 내림 곡선")?.detail == "도달 시각 차이 25% +0 · 50% +0 · 75% +0 · 90% +0ms (최대 0ms, 기준 16ms)")
        #expect(ReleaseVerdict.conclusion([verdict], requestedRounds: 1, stopped: nil) == ReleaseVerdict.confirmed)
    }

    @Test("② 첫 변화는 값이 달라도 정보로만 적고 결론에 넣지 않는다")
    func firstChangeIsInfo() {
        let verdict = ReleaseVerdict.judge(record(testDown: ramp(from: 600, to: 560, firstStep: 594)), baseline: baseline)
        #expect(ReleaseVerdict.firstChange(ramp(from: 600, to: 560, firstStep: 594))?.level == 594)
        #expect(ReleaseVerdict.firstChange(ramp(from: 600, to: 560))?.level == 598.75)
        #expect(outcome(verdict, "② 내림 첫 변화") == .info)
        #expect(outcome(verdict, "⑤ 올림 첫 변화") == .info)
        #expect(item(verdict, "② 내림 첫 변화")?.detail.contains("test 594.00nit(") == true)
        #expect(item(verdict, "② 내림 첫 변화")?.detail.contains("첫 화면 갱신 시점에 따라 달라짐") == true)
        #expect(verdict.differences.isEmpty)
    }

    @Test("끝 값이 1nit 넘게 다르면 ④ 다름")
    func endDiffers() {
        let verdict = ReleaseVerdict.judge(record(testDown: ramp(from: 600, to: 560, end: 558)), baseline: baseline)
        #expect(outcome(verdict, "④ 내림 끝 값") == .different)
        #expect(outcome(verdict, "② 내림 첫 변화") == .info)
    }

    // MARK: 도달 시각 (곡선 판정)

    @Test("도달 시각: 읽은 두 점 사이를 선으로 이어 구한다")
    func reachTimeInterpolation() throws {
        // 0ms 600 → 10ms 580. 변화량 −20: 25% = 595(2.5ms), 50% = 590(5ms), 100% = 580(10ms)
        let single = RampTrace(start: LevelCap(level: 600, cap: 600), points: [TracePoint(t: 0.010, level: 580, cap: 580)])
        #expect(abs(try #require(ReleaseVerdict.reachTime(of: single, fraction: 0.25, end: 580)) - 0.0025) < 1e-12)
        #expect(abs(try #require(ReleaseVerdict.reachTime(of: single, fraction: 0.5, end: 580)) - 0.005) < 1e-12)
        #expect(abs(try #require(ReleaseVerdict.reachTime(of: single, fraction: 1, end: 580)) - 0.010) < 1e-12)

        // 0ms 600 → 10ms 580 → 20ms 560 (변화량 −40): 25% = 5ms, 50% = 10ms, 75% = 15ms, 90% = 18ms
        let two = RampTrace(start: LevelCap(level: 600, cap: 600), points: [
            TracePoint(t: 0.010, level: 580, cap: 580), TracePoint(t: 0.020, level: 560, cap: 560),
        ])
        let times = ReleaseVerdict.reachTimes(two).map { ($0 ?? -1) * 1000 }
        #expect(zip(times, [5.0, 10.0, 15.0, 18.0]).allSatisfy { abs($0 - $1) < 1e-9 })

        // 올림도 같다: 560 → 600
        let up = RampTrace(start: LevelCap(level: 560, cap: 560), points: [
            TracePoint(t: 0.010, level: 580, cap: 580), TracePoint(t: 0.020, level: 600, cap: 600),
        ])
        #expect(zip(ReleaseVerdict.reachTimes(up).map { ($0 ?? -1) * 1000 }, times).allSatisfy { abs($0 - $1) < 1e-9 })
    }

    @Test("도달 시각: 끝 값이 아직 안 닿은 값이면(기록이 끝 값 전에 끝남) 닿지 못함, 안 바뀐 곡선은 nil")
    func reachTimeMissing() {
        let partial = trace(realControlDown, until: 100)
        #expect(ReleaseVerdict.reachTime(of: partial, fraction: 0.9, end: 511.7359313964844) == nil)
        #expect(ReleaseVerdict.reachTime(of: partial, fraction: 0.25, end: 511.7359313964844) != nil)
        #expect(ReleaseVerdict.reachTime(of: flat(600), fraction: 0.5, end: 600) == nil)
        #expect(ReleaseVerdict.reachTimes(flat(600)) == [nil, nil, nil, nil])
    }

    @Test("실제 기록(바퀴 1)은 test와 control의 도달 시각 차이가 기준 안이라 ③·⑤ 같음")
    func realCurves() {
        // 이 두 곡선을 첫 변화에 맞춰 계단끼리 비교한 옛 판정은 ③ 16.32nit로 "다름"이었다.
        let verdict = ReleaseVerdict.judge(
            record(
                controlDown: trace(realControlDown), controlUp: trace(realControlUp),
                testDown: trace(realTestDown), testUp: trace(realTestUp), end: EndState(level: 600, cap: 600, scale: 65946)
            ), baseline: baseline
        )
        #expect(outcome(verdict, "③ 내림 곡선") == .same)
        #expect(outcome(verdict, "⑤ 올림 곡선") == .same)
        #expect(outcome(verdict, "④ 내림 끝 값") == .same)
        #expect(outcome(verdict, "⑤ 올림 끝 값") == .same)
        #expect(verdict.differences.isEmpty)
        #expect(item(verdict, "③ 내림 곡선")?.detail.hasPrefix("도달 시각 차이 25% ") == true)
        #expect(item(verdict, "③ 내림 곡선")?.detail.hasSuffix("기준 16ms)") == true)
    }

    @Test("갱신 한 번 건너뛴 곡선도 같음(건너뛴 점 하나로 계단은 5nit 넘게 어긋난다)")
    func skippedUpdate() {
        let skipped = realControlDown.filter { $0.0 != 78 && $0.0 != 94 }
        let verdict = ReleaseVerdict.judge(record(controlDown: trace(realControlDown), testDown: trace(skipped)), baseline: baseline)
        #expect(outcome(verdict, "③ 내림 곡선") == .same)
        #expect(outcome(verdict, "④ 내림 끝 값") == .same)
    }

    @Test("첫 계단 값만 다르고(−1.8 대 −6.4) 모양이 같으면 ② 정보, ③ 같음, 결론 가 확인")
    func firstStepOnly() {
        var changes = realControlDown
        changes[1].1 = 600 - 1.8  // 첫 계단만 −1.8
        let verdict = ReleaseVerdict.judge(record(controlDown: trace(realControlDown), testDown: trace(changes)), baseline: baseline)
        #expect(outcome(verdict, "② 내림 첫 변화") == .info)
        #expect(item(verdict, "② 내림 첫 변화")?.detail.contains("598.20nit(24ms) / control 593.59nit(24ms)") == true)
        #expect(outcome(verdict, "③ 내림 곡선") == .same)
        #expect(ReleaseVerdict.conclusion([verdict], requestedRounds: 1, stopped: nil) == ReleaseVerdict.confirmed)
    }

    @Test("test가 30ms 늦게 시작하면 ③ 다름(30ms > 16ms), 올림도 같다", arguments: [false, true])
    func lateStart(up: Bool) {
        let changes = up ? realControlUp : realControlDown
        let late = trace(changes, delay: 30, readEvery: 1)
        let early = trace(changes, readEvery: 1)
        let verdict = ReleaseVerdict.judge(
            up ? record(controlUp: early, testUp: late) : record(controlDown: early, testDown: late), baseline: baseline
        )
        let label = up ? "⑤ 올림 곡선" : "③ 내림 곡선"
        #expect(outcome(verdict, label) == .different)
        #expect(item(verdict, label)?.detail == "도달 시각 차이 25% +30 · 50% +30 · 75% +30 · 90% +30ms (최대 30ms, 기준 16ms)")
        #expect(ReleaseVerdict.conclusion([verdict], requestedRounds: 1, stopped: nil).contains(label))
    }

    @Test("경계: 최대 차이 16ms는 같음, 17ms는 다름 (내림·올림)", arguments: [false, true])
    func toleranceBoundary(up: Bool) {
        let changes = up ? realControlUp : realControlDown
        let label = up ? "⑤ 올림 곡선" : "③ 내림 곡선"
        func judged(delay: Int) -> RoundVerdict {
            let early = trace(changes, readEvery: 1)
            let late = trace(changes, delay: delay, readEvery: 1)
            return ReleaseVerdict.judge(up ? record(controlUp: early, testUp: late) : record(controlDown: early, testDown: late), baseline: baseline)
        }
        #expect(outcome(judged(delay: 16), label) == .same)
        #expect(item(judged(delay: 16), label)?.detail.contains("최대 16ms") == true)
        #expect(outcome(judged(delay: 17), label) == .different)
        // test가 빠를 때도 같은 크기로 센다
        let early = ReleaseVerdict.judge(record(controlDown: trace(realControlDown, delay: 17, readEvery: 1), testDown: trace(realControlDown, readEvery: 1)), baseline: baseline)
        #expect(outcome(early, "③ 내림 곡선") == .different)
        #expect(item(early, "③ 내림 곡선")?.detail.contains("−17") == true)
    }

    @Test("둘 다 안 바뀌면 곡선 같음, 한쪽만 안 바뀌면 다름 (내림·올림)", arguments: [false, true])
    func unchanged(up: Bool) {
        let label = up ? "⑤ 올림 곡선" : "③ 내림 곡선"
        func judged(control: RampTrace, test: RampTrace) -> RoundVerdict {
            ReleaseVerdict.judge(up ? record(controlUp: control, testUp: test) : record(controlDown: control, testDown: test), baseline: baseline)
        }
        let moving = trace(up ? realControlUp : realControlDown)
        let still = flat(up ? 511.7359313964844 : 599.9999389648438)

        let both = judged(control: still, test: still)
        #expect(outcome(both, label) == .same)
        #expect(item(both, label)?.detail == "둘 다 안 바뀜")

        let onlyControl = judged(control: moving, test: still)
        #expect(outcome(onlyControl, label) == .different)
        #expect(item(onlyControl, label)?.detail == "test 안 바뀜 / control 바뀜")
        let onlyTest = judged(control: still, test: moving)
        #expect(outcome(onlyTest, label) == .different)
        #expect(item(onlyTest, label)?.detail == "test 바뀜 / control 안 바뀜")
    }

    @Test("1nit보다 적게 바뀐 곡선은 안 바뀐 것으로 본다")
    func tinyChangeCountsAsUnchanged() {
        let verdict = ReleaseVerdict.judge(record(controlDown: flat(600), testDown: trace([(0, 600), (20, 599.5)])), baseline: baseline)
        #expect(outcome(verdict, "③ 내림 곡선") == .same)
        #expect(item(verdict, "③ 내림 곡선")?.detail == "둘 다 안 바뀜")
    }

    @Test("90%에 닿기 전에 기록이 끝나면(끝 값 전) ③ 다름")
    func endedBeforeTarget() {
        let verdict = ReleaseVerdict.judge(
            record(controlDown: trace(realControlDown), testDown: trace(realControlDown, until: 100)), baseline: baseline
        )
        #expect(outcome(verdict, "③ 내림 곡선") == .different)
        #expect(outcome(verdict, "④ 내림 끝 값") == .different)
    }

    @Test("요약에 ③ 기준(도달 시각 16ms)을 적는다")
    func summaryText() {
        let report = ReleaseReport(
            requestedRounds: 1, baseline: baseline, targets: nil, records: [record()], notes: [], restoreNotes: [], ending: "끝", stopped: nil
        ).render()
        #expect(report.contains("25·50·75·90% 도달 시각"))
        #expect(report.contains("최대 16ms"))
        #expect(report.contains("결론: \(ReleaseVerdict.confirmed)"))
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
