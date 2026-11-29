import Testing
@testable import probe

@Suite("ramp 요약 계산")
struct RampAnalysisTests {
    /// (시각 ms, nit) 목록에서 점을 만든다.
    private func levels(_ pairs: [(Double, Double)]) -> [RampLevelPoint] {
        pairs.map { RampLevelPoint(tMs: $0.0, nits: $0.1) }
    }

    private func press(_ tMs: Double, key: RampKey = .up, isRepeat: Bool = false) -> RampKeyPoint {
        RampKeyPoint(tMs: tMs, key: key, state: .down, isRepeat: isRepeat)
    }

    private func analyze(
        _ points: [RampLevelPoint], keys: [RampKeyPoint] = [], sliders: [RampSliderPoint] = []
    ) -> RampAnalysis {
        RampAnalysis.analyze(levels: points, keys: keys, sliders: sliders)
    }

    /// 시작 값 100nit, 1000ms에 시작해서 8ms마다 10nit씩 오르는 직선 램프(10단계).
    private var straight: [RampLevelPoint] {
        [RampLevelPoint(tMs: 0, nits: 100)] + (0..<10).map { RampLevelPoint(tMs: 1000 + Double($0) * 8, nits: 110 + Double($0) * 10) }
    }

    // MARK: 구간 나누기

    @Test("변화가 없으면 구간이 없다")
    func noChange() {
        #expect(analyze(levels([(0, 100)])).segments.isEmpty)
        #expect(analyze([]).segments.isEmpty)
    }

    @Test("직선 램프 하나: 시작·끝·걸린 시간·레벨·횟수")
    func straightRamp() throws {
        let segment = try #require(analyze(straight).segments.first)
        #expect(analyze(straight).segments.count == 1)
        #expect(segment.startMs == 1000)
        #expect(segment.endMs == 1072)
        #expect(segment.durationMs == 72)
        #expect(segment.startNits == 100)
        #expect(segment.endNits == 200)
        #expect(segment.changeCount == 10)
        #expect(segment.gapMedianMs == 8)
        #expect(segment.gapMaxMs == 8)
        #expect(segment.pauseCount == 0)
        #expect(segment.longestPauseMs == nil)
        #expect(!segment.directionChanged)
    }

    @Test("변화가 한 번뿐인 구간은 간격이 비어 있다")
    func singleChange() throws {
        let segment = try #require(analyze(levels([(0, 100), (1000, 110)])).segments.first)
        #expect(segment.changeCount == 1)
        #expect(segment.durationMs == 0)
        #expect(segment.gapMedianMs == nil)
        #expect(segment.gapMaxMs == nil)
        #expect(segment.reachMs[10] == 0)
        #expect(segment.reachMs[90] == 0)
    }

    @Test("기준 하나: 간격 100ms 이하는 이어지고, 100.1ms부터 새 구간이다")
    func quietGapBoundary() {
        let continued = analyze(levels([(0, 100), (1000, 110), (1100, 120)]))
        #expect(continued.segments.count == 1)
        #expect(continued.segments[0].changeCount == 2)
        #expect(continued.segments[0].endMs == 1100)

        let split = analyze(levels([(0, 100), (1000, 110), (1100.1, 120)]))
        #expect(split.segments.count == 2)
        #expect(split.segments[0].changeCount == 1)
        #expect(split.segments[1].startMs == 1100.1)
    }

    @Test("첫 변화는 시작 값과의 간격이 짧아도 늘 새 구간이다")
    func firstChangeAlwaysOpensSegment() throws {
        let segment = try #require(analyze(levels([(0, 100), (30, 110)])).segments.first)
        #expect(segment.startMs == 30)
        #expect(segment.quietBeforeMs == 30)
    }

    @Test("앞 간격 120ms 뒤의 31ms 램프도 한 구간으로 잡힌다 (모든 변화가 어느 구간에 든다)")
    func rampAfterModerateQuiet() {
        // 첫 램프 뒤 120ms 조용했다가 31ms 간격 램프. 예전 기준(150/100)에서는 이 램프 전체가 구간 밖이었다.
        var points = levels([(0, 100), (1000, 110), (1031, 120)])
        points += (0..<8).map { RampLevelPoint(tMs: 1151 + Double($0) * 31, nits: 130 + Double($0) * 10) }
        let result = analyze(points)
        #expect(result.segments.count == 2)
        #expect(result.segments.map(\.changeCount) == [2, 8])
        #expect(result.segments.map(\.changeCount).reduce(0, +) == points.count - 1)
        #expect(result.segments[1].startMs == 1151)
        #expect(result.segments[1].endMs == 1151 + 7 * 31)
        #expect(result.segments[1].gapMedianMs == 31)
    }

    @Test("앞 조용함: 첫 구간은 시작 값을 읽은 첫 표본부터, 둘째부터는 앞 구간의 마지막 변화부터")
    func quietBefore() throws {
        let result = analyze(levels([(2, 100), (1002, 110), (1010, 120), (1130, 130), (1138, 140)]))
        #expect(result.segments.count == 2)
        #expect(result.segments[0].quietBeforeMs == 1000)
        #expect(result.segments[1].quietBeforeMs == 120)
    }

    @Test("구간 사이 간격이 길어도 새 구간이고, 긴 멈춤은 앞 조용함으로 드러난다")
    func twoSegments() {
        let result = analyze(levels([(0, 100), (1000, 110), (1008, 120), (1158.1, 130), (1166.1, 140)]))
        #expect(result.segments.count == 2)
        #expect(result.segments[1].startMs == 1158.1)
        #expect(result.segments[1].startNits == 120)
        #expect(result.segments[1].endNits == 140)
        #expect(abs(result.segments[1].quietBeforeMs - 150.1) < 1e-9)
    }

    // MARK: 멈춤

    @Test("멈춤: 구간 안에서 50ms를 넘게 안 바뀐 곳 (경계 50은 세지 않는다)")
    func pauses() throws {
        // 간격 8, 50(경계), 60, 100, 8
        let points = levels([(0, 100), (1000, 110), (1008, 120), (1058, 130), (1118, 140), (1218, 150), (1226, 160)])
        let segment = try #require(analyze(points).segments.first)
        #expect(segment.changeCount == 6)
        #expect(segment.pauseCount == 2)
        #expect(segment.longestPauseMs == 100)
        #expect(segment.gapMaxMs == 100)
        #expect(segment.gapMedianMs == 50)
    }

    // MARK: 도달 시각

    @Test("직선 램프: 10·25·50·75·90% 도달 시각은 구간 시작 기준")
    func reachStraight() throws {
        let segment = try #require(analyze(straight).segments.first)
        // 100→200nit, 단계마다 10%. 첫 변화(t=0)에서 110nit(10%).
        #expect(segment.reachMs == [10: 0, 25: 16, 50: 32, 75: 56, 90: 64])
    }

    @Test("점점 느려지는 램프: 앞쪽에서 많이 움직이고 뒤로 갈수록 도달 시각이 벌어진다")
    func reachDecelerating() throws {
        // 남은 거리의 절반씩 가까이 가고 간격은 8ms씩 늘어난다: 100→(+50)→(+25)→...
        var points = [RampLevelPoint(tMs: 0, nits: 100)]
        var time = 1000.0
        var level = 100.0
        var gap = 8.0
        for _ in 0..<8 {
            level += (200 - level) / 2
            points.append(RampLevelPoint(tMs: time, nits: level))
            time += gap
            gap += 8
        }
        // 간격이 100을 넘지 않는다(8…56). 끝 레벨은 200에 가까워 변화량 기준은 구간 끝 레벨이다.
        let segment = try #require(analyze(points).segments.first)
        #expect(segment.changeCount == 8)
        let reach = segment.reachMs
        let times = RampAnalysis.reachPercents.compactMap { reach[$0] }
        #expect(times.count == 5)
        #expect(times == times.sorted())
        // 첫 변화가 이미 전체의 절반 넘게(약 50/99.6) → 10·25·50%는 0ms
        #expect(reach[10] == 0)
        #expect(reach[25] == 0)
        #expect(reach[50] == 0)
        #expect(reach[75]! > 0)
        #expect(reach[90]! > reach[75]!)
    }

    @Test("내리는 구간도 같은 방식으로 센다")
    func reachDown() throws {
        let points = levels([(0, 200), (1000, 190), (1008, 180), (1016, 170), (1024, 160), (1032, 150), (1040, 140), (1048, 130), (1056, 120), (1064, 110), (1072, 100)])
        let segment = try #require(analyze(points).segments.first)
        #expect(segment.startNits == 200)
        #expect(segment.endNits == 100)
        #expect(segment.reachMs == [10: 0, 25: 16, 50: 32, 75: 56, 90: 64])
    }

    @Test("방향 바뀜: 오르내림이 섞이면 표시하고 도달 시각은 비운다")
    func directionChanged() throws {
        let points = levels([(0, 100), (1000, 120), (1008, 140), (1016, 130), (1024, 150)])
        let segment = try #require(analyze(points).segments.first)
        #expect(segment.directionChanged)
        #expect(segment.reachMs.isEmpty)
        #expect(segment.changeCount == 4)
    }

    // MARK: 키

    @Test("구간 직전 500ms 안의 마지막 눌림과 지연, 구간 안 눌림 수")
    func precedingKey() throws {
        let keys = [press(400, key: .down), press(700), press(1000 - 12.5, isRepeat: true), press(1020, isRepeat: true), press(1060, isRepeat: true), press(1500)]
        let segment = try #require(analyze(straight, keys: keys).segments.first)
        #expect(segment.precedingKey == RampSegment.PrecedingKey(key: .up, isRepeat: true, delayMs: 12.5))
        #expect(segment.keyPressCount == 2)
    }

    @Test("직전 키: 500ms 밖이거나 뗌뿐이면 없다 (경계 500은 포함)")
    func precedingKeyLimits() throws {
        let outside = try #require(analyze(straight, keys: [press(499.9)]).segments.first)
        #expect(outside.precedingKey == nil)
        let boundary = try #require(analyze(straight, keys: [press(500)]).segments.first)
        #expect(boundary.precedingKey?.delayMs == 500)
        let release = RampKeyPoint(tMs: 990, key: .up, state: .up, isRepeat: false)
        let onlyRelease = try #require(analyze(straight, keys: [release]).segments.first)
        #expect(onlyRelease.precedingKey == nil)
        #expect(onlyRelease.keyPressCount == 0)
    }

    @Test("키마다 지연: 눌림 뒤 처음 바뀔 때까지, 500ms 안에 안 바뀌면 변화 없음")
    func keyDelays() {
        let keys = [press(990), press(1000), press(1050), press(1072.1), press(1572), press(1572.1)]
        let delays = analyze(straight, keys: keys).keyDelays.map(\.delayMs)
        // 마지막 변화 시각은 1072. 1072.1 이후는 바뀐 적이 없어 모두 변화 없음.
        #expect(delays == [10, 0, 6, nil, nil, nil])
    }

    @Test("키 지연의 경계: 정확히 500ms 뒤의 변화는 센다")
    func keyDelayBoundary() {
        let points = levels([(0, 100), (1500, 110)])
        #expect(analyze(points, keys: [press(1000)]).keyDelays.map(\.delayMs) == [500])
        #expect(analyze(points, keys: [press(999.9)]).keyDelays.map(\.delayMs) == [nil])
    }

    @Test("시작 값(첫 점)은 변화가 아니다: 시작 직후 누른 키의 지연에 쓰지 않는다")
    func startValueIsNotChange() {
        let points = levels([(0, 100)])
        #expect(analyze(points, keys: [press(0)]).keyDelays.map(\.delayMs) == [nil])
    }

    @Test("뗌은 키마다 지연 목록에 넣지 않는다")
    func releaseNotInDelays() {
        let release = RampKeyPoint(tMs: 1000, key: .up, state: .up, isRepeat: false)
        #expect(analyze(straight, keys: [release]).keyDelays.isEmpty)
    }

    // MARK: 슬라이더

    @Test("슬라이더: 구간 시작 500ms 전부터 끝까지 읽힌 값의 처음 값(이전 값)과 마지막 값")
    func slider() throws {
        let sliders = [
            RampSliderPoint(tMs: 0, value: 0.5),
            RampSliderPoint(tMs: 700, value: 0.5625),
            RampSliderPoint(tMs: 1030, value: 0.625),
            RampSliderPoint(tMs: 2000, value: 0.9),
        ]
        let segment = try #require(analyze(straight, sliders: sliders).segments.first)
        #expect(segment.slider == RampSegment.SliderChange(from: 0.5, to: 0.625, changes: 2))
    }

    @Test("슬라이더: 창 안에 읽힌 값이 없으면 변화 없음")
    func sliderNone() throws {
        let segment = try #require(analyze(straight, sliders: [RampSliderPoint(tMs: 0, value: 0.5)]).segments.first)
        #expect(segment.slider == nil)
    }

    @Test("슬라이더: 창 앞에 읽은 값이 없으면 from은 nil")
    func sliderWithoutBaseline() throws {
        let segment = try #require(analyze(straight, sliders: [RampSliderPoint(tMs: 600, value: 0.6)]).segments.first)
        #expect(segment.slider == RampSegment.SliderChange(from: nil, to: 0.6, changes: 1))
    }

    // MARK: 줄에서 점으로

    @Test("레벨 점: 레벨을 못 읽은 줄과 cap만 바뀐 줄은 건너뛴다")
    func levelPoints() {
        let clock = RampClock(startNs: 0, startEpochMicroseconds: 0)
        func row(_ ms: UInt64, level: Int64?, cap: Int64? = 1) -> RampLevelRow {
            RampLevelRow(ns: ms * 1_000_000, reading: RampLevelReading(levelRaw: level, capRaw: cap, error: level == nil ? "x" : nil))
        }
        let rows = [row(0, level: 100 * 65536), row(10, level: nil, cap: nil), row(20, level: 100 * 65536, cap: 2), row(30, level: 110 * 65536)]
        #expect(RampAnalysis.levelPoints(from: rows, clock: clock) == [RampLevelPoint(tMs: 0, nits: 100), RampLevelPoint(tMs: 30, nits: 110)])
    }

    // MARK: 표본 통계

    @Test("중앙값과 백분위")
    func statistics() {
        #expect(median([]) == nil)
        #expect(median([3, 1, 2]) == 2)
        #expect(median([4, 1, 2, 3]) == 2.5)
        #expect(percentile([], 99) == nil)
        #expect(percentile(Array(1...100).map(Double.init), 99) == 99)
        #expect(percentile(Array(1...100).map(Double.init), 100) == 100)
        #expect(percentile([5], 99) == 5)
    }

    @Test("표본 통계: 간격 중앙값·99백분위·최대, 8ms 넘은 수, 읽는 데 걸린 시간")
    func samplingStats() {
        // 간격 4ms ×98, 12ms, 20ms
        let intervals = [UInt64](repeating: 4_000_000, count: 98) + [12_000_000, 20_000_000]
        let stats = RampSamplingStats(tickCount: 101, intervalsNs: intervals, readDurationsNs: [50_000, 30_000, 70_000])
        #expect(stats.sampleCount == 101)
        #expect(stats.intervalMedianMs == 4)
        #expect(stats.intervalP99Ms == 12)
        #expect(stats.intervalMaxMs == 20)
        #expect(stats.slowIntervalCount == 2)
        #expect(stats.readMedianMs == 0.05)
        #expect(stats.readMaxMs == 0.07)
    }

    @Test("표본이 없어도 통계는 비어 있을 뿐 죽지 않는다")
    func emptyStats() {
        let stats = RampSamplingStats(tickCount: 0, intervalsNs: [], readDurationsNs: [])
        #expect(stats.intervalMedianMs == nil)
        #expect(stats.slowIntervalCount == 0)
    }

    @Test("키 개수: 종류마다 눌림·반복·뗌")
    func keyCounts() {
        func record(_ key: RampKey, _ state: RampKeyState, _ isRepeat: Bool) -> RampKeyRecord {
            RampKeyRecord(ns: 0, kind: .key(RampKeyEvent(key: key, state: state, isRepeat: isRepeat, modifiers: .init())))
        }
        let counts = RampKeyCounts([
            record(.up, .down, false), record(.up, .down, true), record(.up, .down, true), record(.up, .up, false),
            record(.down, .down, false), record(.down, .up, false), RampKeyRecord(ns: 0, kind: .tapReenabled),
        ])
        #expect(counts.up == .init(press: 1, repeatPress: 2, release: 1))
        #expect(counts.down == .init(press: 1, repeatPress: 0, release: 1))
        #expect(counts.tapReenabled == 1)
    }

    @Test("요약 글: 구간·키 지연·전체가 들어 있고, 도달 시각이 비면 -로 쓴다")
    func summaryText() {
        let analysis = analyze(straight, keys: [press(990)])
        let text = RampSummary(
            analysis: analysis,
            sampling: RampSamplingStats(tickCount: 10, intervalsNs: [4_000_000], readDurationsNs: [10_000]),
            keyCounts: RampKeyCounts([]), keyTapPlacement: "cghidEventTap", logLineCount: 3, logNote: nil,
            folderPath: "/tmp/x", seconds: 30
        ).lines().joined(separator: "\n")
        #expect(text.contains("### 구간 1"))
        #expect(text.contains("앞 조용함 1000.0 ms · 시작 1000.0 ms"))
        #expect(!text.contains("구간에 들지 않은"))
        #expect(text.contains("레벨 100.00 → 200.00 nit · 바뀐 횟수 10"))
        #expect(text.contains("10% 0.0 · 25% 16.0 · 50% 32.0 · 75% 56.0 · 90% 64.0"))
        #expect(text.contains("t=990.0 ms  올림 눌림  10.0 ms"))
        #expect(text.contains("통합 로그: 3줄"))
        #expect(text.contains("기록 폴더: /tmp/x"))
    }
}
