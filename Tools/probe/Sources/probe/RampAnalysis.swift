import Foundation

// `ramp` 요약 계산. 숫자만 내고 해석(곡선 맞추기 등)은 하지 않는다. 모두 순수 함수라 합성 기록으로 시험한다. (#88)

/// 레벨이 바뀐 때 하나. 첫 점은 기록 시작 때의 값이고, 그 뒤 점은 모두 "바뀐 때"다.
struct RampLevelPoint: Equatable, Sendable {
    let tMs: Double
    let nits: Double
}

struct RampSliderPoint: Equatable, Sendable {
    let tMs: Double
    let value: Double
}

struct RampKeyPoint: Equatable, Sendable {
    let tMs: Double
    let key: RampKey
    let state: RampKeyState
    let isRepeat: Bool

    /// 눌림(반복 포함).
    var isPress: Bool { state == .down }
}

/// 구간을 나누는 기준(ms). 기본값은 `RampTuning.swift`.
struct RampThresholds: Equatable, Sendable {
    var quietBefore = rampQuietBefore
    var quietAfter = rampQuietAfter
    var pause = rampPauseThreshold
    var lookback = rampLookback
    var keyDelayLimit = rampKeyDelayLimit
}

/// 변화 구간 하나. 시각은 기록 시작 기준 ms다.
struct RampSegment: Equatable, Sendable {
    struct PrecedingKey: Equatable, Sendable {
        let key: RampKey
        let isRepeat: Bool
        let delayMs: Double
    }

    struct SliderChange: Equatable, Sendable {
        /// 창이 시작될 때 슬라이더 값(그 앞에 읽은 값이 없으면 nil).
        let from: Double?
        let to: Double
        let changes: Int
    }

    let startMs: Double
    let endMs: Double
    let startNits: Double
    let endNits: Double
    /// 바뀐 횟수(구간의 첫 변화 포함).
    let changeCount: Int
    /// 구간 안 변화 사이 간격. 변화가 한 번뿐이면 nil.
    let gapMedianMs: Double?
    let gapMaxMs: Double?
    let pauseCount: Int
    let longestPauseMs: Double?
    /// 오르내림이 섞였으면 true. 이때 `reachMs`는 비어 있다.
    let directionChanged: Bool
    /// 전체 변화량의 10·25·50·75·90%에 처음 닿은 시각(구간 시작 기준 ms).
    let reachMs: [Int: Double]
    let precedingKey: PrecedingKey?
    let keyPressCount: Int
    let slider: SliderChange?

    var durationMs: Double { endMs - startMs }
}

/// 눌림 하나와 그 뒤 처음 레벨이 바뀔 때까지의 지연. 한도 안에 안 바뀌면 `delayMs`가 nil("변화 없음").
struct RampKeyDelay: Equatable, Sendable {
    let key: RampKeyPoint
    let delayMs: Double?
}

struct RampAnalysis: Equatable, Sendable {
    static let reachPercents = [10, 25, 50, 75, 90]

    var segments: [RampSegment]
    var keyDelays: [RampKeyDelay]
    /// 어느 구간에도 들지 않은 변화 수. 앞 변화와의 간격이 `quietAfter`보다 길고 `quietBefore` 이하인 변화가 여기 든다.
    var strayChanges: Int

    /// - levels: 시각순. 첫 점은 시작 값.
    static func analyze(
        levels: [RampLevelPoint], keys: [RampKeyPoint], sliders: [RampSliderPoint],
        thresholds: RampThresholds = RampThresholds()
    ) -> RampAnalysis {
        let presses = keys.filter(\.isPress)
        var segments: [RampSegment] = []
        var stray = 0
        var index = 1
        while index < levels.count {
            // 구간 시작: 앞 변화(첫 변화면 시작 값)와의 간격이 quietBefore를 넘는 변화.
            guard levels[index].tMs - levels[index - 1].tMs > thresholds.quietBefore else {
                stray += 1
                index += 1
                continue
            }
            // 구간 끝: 다음 변화까지 quietAfter를 넘게 조용한 변화(또는 마지막 변화).
            var last = index
            while last + 1 < levels.count, levels[last + 1].tMs - levels[last].tMs <= thresholds.quietAfter {
                last += 1
            }
            segments.append(makeSegment(
                levels: levels, first: index, last: last, presses: presses, sliders: sliders, thresholds: thresholds
            ))
            index = last + 1
        }
        return RampAnalysis(
            segments: segments,
            keyDelays: presses.map { delay(after: $0, levels: levels, limit: thresholds.keyDelayLimit) },
            strayChanges: stray
        )
    }

    /// 레지스트리 줄에서 레벨이 바뀐 점만 뽑는다. 레벨을 못 읽은 줄과, cap만 바뀌어 레벨이 그대로인 줄은 건너뛴다.
    static func levelPoints(from rows: [RampLevelRow], clock: RampClock) -> [RampLevelPoint] {
        var points: [RampLevelPoint] = []
        var previous: Int64?
        for row in rows {
            guard let raw = row.reading.levelRaw, raw != previous else { continue }
            previous = raw
            points.append(RampLevelPoint(tMs: clock.milliseconds(row.ns), nits: RampLevelReading.nits(fromRaw: raw)))
        }
        return points
    }

    // MARK: 구간 하나

    private static func makeSegment(
        levels: [RampLevelPoint], first: Int, last: Int, presses: [RampKeyPoint], sliders: [RampSliderPoint],
        thresholds: RampThresholds
    ) -> RampSegment {
        let startMs = levels[first].tMs
        let endMs = levels[last].tMs
        let startNits = levels[first - 1].nits
        let endNits = levels[last].nits

        let steps = (first...last).map { levels[$0].nits - levels[$0 - 1].nits }
        let directionChanged = steps.contains { $0 > 0 } && steps.contains { $0 < 0 }

        let gaps = first < last ? ((first + 1)...last).map { levels[$0].tMs - levels[$0 - 1].tMs } : []
        let pauses = gaps.filter { $0 > thresholds.pause }

        var reach: [Int: Double] = [:]
        let total = endNits - startNits
        if !directionChanged, total != 0 {
            for percent in reachPercents {
                // 부동소수점 오차로 정확히 경계인 값을 놓치지 않게 아주 작은 여유를 둔다.
                let target = Double(percent) / 100 - 1e-9
                if let hit = (first...last).first(where: { (levels[$0].nits - startNits) / total >= target }) {
                    reach[percent] = levels[hit].tMs - startMs
                }
            }
        }

        let preceding = presses.last { $0.tMs <= startMs && $0.tMs >= startMs - thresholds.lookback }
        return RampSegment(
            startMs: startMs, endMs: endMs, startNits: startNits, endNits: endNits,
            changeCount: last - first + 1,
            gapMedianMs: median(gaps), gapMaxMs: gaps.max(),
            pauseCount: pauses.count, longestPauseMs: pauses.max(),
            directionChanged: directionChanged, reachMs: reach,
            precedingKey: preceding.map { RampSegment.PrecedingKey(key: $0.key, isRepeat: $0.isRepeat, delayMs: startMs - $0.tMs) },
            keyPressCount: presses.filter { $0.tMs >= startMs && $0.tMs <= endMs }.count,
            slider: sliderChange(sliders, from: startMs - thresholds.lookback, to: endMs)
        )
    }

    /// 슬라이더는 바로 뛰고 백라이트 레벨은 뒤따르므로, 구간 시작 전 `lookback`부터 구간 끝까지를 본다.
    private static func sliderChange(_ sliders: [RampSliderPoint], from windowStart: Double, to windowEnd: Double) -> RampSegment.SliderChange? {
        let inside = sliders.filter { $0.tMs >= windowStart && $0.tMs <= windowEnd }
        guard let final = inside.last else { return nil }
        let before = sliders.last { $0.tMs < windowStart }
        return RampSegment.SliderChange(from: before?.value, to: final.value, changes: inside.count)
    }

    private static func delay(after press: RampKeyPoint, levels: [RampLevelPoint], limit: Double) -> RampKeyDelay {
        // levels[0]은 시작 값이지 변화가 아니다.
        guard let change = levels.dropFirst().first(where: { $0.tMs >= press.tMs }), change.tMs - press.tMs <= limit else {
            return RampKeyDelay(key: press, delayMs: nil)
        }
        return RampKeyDelay(key: press, delayMs: change.tMs - press.tMs)
    }
}

// MARK: 표본 통계

/// 통계 함수. 비어 있으면 nil.
func median(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let middle = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
}

/// 가장 가까운 순위(nearest-rank) 백분위. `percent`는 0–100.
func percentile(_ values: [Double], _ percent: Double) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let rank = Int((percent / 100 * Double(sorted.count)).rounded(.up))
    return sorted[min(max(rank, 1), sorted.count) - 1]
}

/// 레벨 읽기를 믿을 수 있는지 판단하는 숫자.
struct RampSamplingStats: Equatable, Sendable {
    let sampleCount: Int
    let intervalMedianMs: Double?
    let intervalP99Ms: Double?
    let intervalMaxMs: Double?
    /// 간격이 `rampTrustedInterval`(8ms)을 넘은 표본 수.
    let slowIntervalCount: Int
    let readMedianMs: Double?
    let readMaxMs: Double?

    init(tickCount: Int, intervalsNs: [UInt64], readDurationsNs: [UInt64]) {
        let intervals = intervalsNs.map { Double($0) / 1_000_000 }
        let reads = readDurationsNs.map { Double($0) / 1_000_000 }
        sampleCount = tickCount
        intervalMedianMs = median(intervals)
        intervalP99Ms = percentile(intervals, 99)
        intervalMaxMs = intervals.max()
        slowIntervalCount = intervals.filter { $0 > rampTrustedInterval }.count
        readMedianMs = median(reads)
        readMaxMs = reads.max()
    }
}

/// 밝기 키 개수. 종류(올림·내림)마다 눌림, 반복, 뗌.
struct RampKeyCounts: Equatable, Sendable {
    struct Count: Equatable, Sendable {
        var press = 0
        var repeatPress = 0
        var release = 0
    }

    var up = Count()
    var down = Count()
    var tapReenabled = 0

    init(_ records: [RampKeyRecord]) {
        for record in records {
            switch record.kind {
            case .tapReenabled:
                tapReenabled += 1
            case .key(let event):
                var count = event.key == .up ? up : down
                switch (event.state, event.isRepeat) {
                case (.down, false): count.press += 1
                case (.down, true): count.repeatPress += 1
                case (.up, _): count.release += 1
                }
                if event.key == .up { up = count } else { down = count }
            }
        }
    }
}
