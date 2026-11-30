import Foundation

// `release-check` 판정(지시서 §5). 모두 순수 함수라 가짜 곡선으로 시험한다. (Refs #88)

struct LevelCap: Equatable, Sendable {
    var level: Double
    var cap: Double
}

/// 곡선의 한 점. `t`는 기준 시각(슬라이더 함수를 부른 때, 또는 hold 시작)에서 흐른 초다.
struct TracePoint: Equatable, Sendable {
    var t: TimeInterval
    var level: Double
    var cap: Double
}

/// `setSmoothly` 한 번의 기록. `start`는 부르기 바로 전에 읽은 값이고, `points`는 시각 순서다.
struct RampTrace: Equatable, Sendable {
    var start: LevelCap
    var points: [TracePoint]
}

/// 기준 값 B. 슬라이더 1.0에서 0.5초 동안 안 바뀐 값이다.
struct ReleaseBaseline: Equatable, Sendable {
    var level: Double
    var cap: Double
    var slider: Float
    /// `Brightness_Scale`. 못 읽으면 nil
    var scale: Double?
}

/// `test_up` 뒤 끝 상태
struct EndState: Equatable, Sendable {
    var level: Double
    var cap: Double
    var scale: Double?
}

/// 끝까지 돈 바퀴 하나
struct RoundRecord: Equatable, Sendable {
    var round: Int
    var controlDown: RampTrace
    var controlUp: RampTrace
    /// hold 3초 동안 읽은 값. `t`는 hold 시작부터다.
    var hold: [TracePoint]
    var testDown: RampTrace
    var testUp: RampTrace
    var end: EndState
}

/// 같음 기준. Claude가 정한 값이다. 요약에 같이 적는다.
enum ReleaseCriteria {
    static let holdNits: Double = 1
    static let endNits: Double = 1
    /// 이 값(nit)보다 적게 바뀐 곡선은 "안 바뀜"으로 본다.
    static let changedMinNits: Double = 1
    /// 곡선을 비교하는 도달 비율: 변화량(끝 값 − 시작 값)의 25·50·75·90%
    static let reachFractions: [Double] = [0.25, 0.5, 0.75, 0.9]
    /// test와 control의 같은 비율 도달 시각 차이가 이 값(ms) 이하면 같음(120Hz 화면 갱신 두 번)
    static let reachToleranceMs: Double = 16

    static let text = "① B에서 1nit 안이면 유지(정보, 실패 아님) · ② 첫 변화 값·시각(정보, 첫 화면 갱신 시점에 따라 달라짐) · "
        + "③ 곡선: 변화량의 25·50·75·90% 도달 시각(부른 때부터)의 test–control 차이 최대 16ms(level) · "
        + "④ 끝 값 level·cap 1nit · ⑤ 올림에 ②–④와 같은 기준 · ⑥ level·cap은 B와 1nit, Brightness_Scale은 같은 값(읽었을 때)"
}

enum ItemOutcome: String, Equatable, Sendable {
    case same = "같음"
    case different = "다름"
    case info = "정보"
}

struct VerdictItem: Equatable, Sendable {
    var label: String
    var outcome: ItemOutcome
    var detail: String
}

struct RoundVerdict: Equatable, Sendable {
    var round: Int
    var items: [VerdictItem]

    var differences: [VerdictItem] { items.filter { $0.outcome == .different } }
}

enum ReleaseVerdict {
    static let confirmed = "가 확인: 엔진이 macOS 값을 써 둔 상태는 흔들기 뒤와 같다"

    struct FirstChange: Equatable, Sendable {
        /// 부른 때부터 흐른 초
        var t: TimeInterval
        var level: Double
    }

    /// 부른 뒤 레벨이 처음 바뀐 점. 안 바뀌었으면 nil
    static func firstChange(_ trace: RampTrace) -> FirstChange? {
        trace.points.first { $0.t >= 0 && $0.level != trace.start.level }.map { FirstChange(t: $0.t, level: $0.level) }
    }

    /// 변화량 Δ = 끝 값 − 시작 값(level). `endValue`가 끝 값이다.
    static func change(_ trace: RampTrace) -> Double {
        endValue(trace).level - trace.start.level
    }

    /// level이 시작 값에서 끝 값(`end`)까지 가는 길의 `fraction`(0–1)에 처음 닿은 시각(부른 때부터 초).
    /// 읽은 두 점 사이에서 지나가면 두 점을 선으로 이어 그 시각을 구한다. 시작 값은 t = 0의 점으로 본다.
    /// 시작과 끝이 같거나 끝내 닿지 못하면 nil.
    static func reachTime(of trace: RampTrace, fraction: Double, end: Double) -> TimeInterval? {
        let total = end - trace.start.level
        guard total != 0 else { return nil }
        var previous = (t: 0.0, progress: 0.0)
        for point in trace.points where point.t >= 0 {
            let progress = (point.level - trace.start.level) / total
            if progress >= fraction {
                guard progress > previous.progress else { return point.t }
                return previous.t + (fraction - previous.progress) / (progress - previous.progress) * (point.t - previous.t)
            }
            previous = (point.t, progress)
        }
        return nil
    }

    /// `ReleaseCriteria.reachFractions` 각각의 도달 시각. 닿지 못한 비율은 nil
    static func reachTimes(_ trace: RampTrace) -> [TimeInterval?] {
        let end = endValue(trace).level
        return ReleaseCriteria.reachFractions.map { reachTime(of: trace, fraction: $0, end: end) }
    }

    /// 마지막으로 읽은 값(1초 뒤)
    static func endValue(_ trace: RampTrace) -> LevelCap {
        trace.points.last.map { LevelCap(level: $0.level, cap: $0.cap) } ?? trace.start
    }

    /// hold 동안 B에서 가장 많이 벗어난 값(level·cap 중 큰 쪽). 기록이 없으면 nil
    static func holdDeviation(_ points: [TracePoint], baseline: ReleaseBaseline) -> Double? {
        points.map { max(abs($0.level - baseline.level), abs($0.cap - baseline.cap)) }.max()
    }

    static func judge(_ record: RoundRecord, baseline: ReleaseBaseline) -> RoundVerdict {
        var items: [VerdictItem] = []

        let holdLabel = "① 써 둔 값 유지"
        if let deviation = holdDeviation(record.hold, baseline: baseline) {
            let kept = deviation <= ReleaseCriteria.holdNits
            items.append(VerdictItem(
                label: holdLabel, outcome: .info,
                detail: (kept ? "유지" : "macOS가 덮어씀") + ": B에서 최대 \(twoDecimals(deviation))nit"
            ))
        } else {
            items.append(VerdictItem(label: holdLabel, outcome: .info, detail: "기록 없음"))
        }

        items += rampItems(
            labels: RampLabels(firstChange: "② 내림 첫 변화", curve: "③ 내림 곡선", end: "④ 내림 끝 값"),
            test: record.testDown, control: record.controlDown
        )
        items += rampItems(
            labels: RampLabels(firstChange: "⑤ 올림 첫 변화", curve: "⑤ 올림 곡선", end: "⑤ 올림 끝 값"),
            test: record.testUp, control: record.controlUp
        )
        items.append(endItem(record.end, baseline: baseline))
        return RoundVerdict(round: record.round, items: items)
    }

    private struct RampLabels {
        var firstChange: String
        var curve: String
        var end: String
    }

    private static func rampItems(labels: RampLabels, test: RampTrace, control: RampTrace) -> [VerdictItem] {
        var items: [VerdictItem] = []
        items.append(firstChangeItem(label: labels.firstChange, test: firstChange(test), control: firstChange(control)))
        items.append(curveItem(label: labels.curve, test: test, control: control))

        let testEnd = endValue(test)
        let controlEnd = endValue(control)
        let same = abs(testEnd.level - controlEnd.level) <= ReleaseCriteria.endNits
            && abs(testEnd.cap - controlEnd.cap) <= ReleaseCriteria.endNits
        items.append(VerdictItem(
            label: labels.end, outcome: same ? .same : .different,
            detail: "level test \(twoDecimals(testEnd.level)) / control \(twoDecimals(controlEnd.level)), "
                + "cap test \(twoDecimals(testEnd.cap)) / control \(twoDecimals(controlEnd.cap)) (기준 \(twoDecimals(ReleaseCriteria.endNits)))"
        ))
        return items
    }

    /// ② 첫 변화: 값과 시각만 적는다. 첫 계단 값은 부른 시각과 첫 화면 갱신 사이 간격에 따라 달라져서 결론에 넣지 않는다.
    private static func firstChangeItem(label: String, test: FirstChange?, control: FirstChange?) -> VerdictItem {
        func text(_ change: FirstChange?) -> String {
            change.map { "\(twoDecimals($0.level))nit(\(milliseconds($0.t))ms)" } ?? "안 바뀜"
        }
        return VerdictItem(
            label: label, outcome: .info,
            detail: "test \(text(test)) / control \(text(control)), 첫 화면 갱신 시점에 따라 달라짐"
        )
    }

    /// ③·⑤ 곡선: 변화량의 25·50·75·90%에 닿은 시각(부른 때부터)의 test–control 차이
    private static func curveItem(label: String, test: RampTrace, control: RampTrace) -> VerdictItem {
        let testMoved = abs(change(test)) >= ReleaseCriteria.changedMinNits
        let controlMoved = abs(change(control)) >= ReleaseCriteria.changedMinNits
        switch (testMoved, controlMoved) {
        case (false, false):
            return VerdictItem(label: label, outcome: .same, detail: "둘 다 안 바뀜")
        case (true, false), (false, true):
            return VerdictItem(
                label: label, outcome: .different,
                detail: "test \(testMoved ? "바뀜" : "안 바뀜") / control \(controlMoved ? "바뀜" : "안 바뀜")"
            )
        case (true, true):
            break
        }

        let testTimes = reachTimes(test)
        let controlTimes = reachTimes(control)
        var parts: [String] = []
        var missing: [String] = []
        var worst = 0.0
        for (index, fraction) in ReleaseCriteria.reachFractions.enumerated() {
            let percent = "\(Int((fraction * 100).rounded()))%"
            guard let a = testTimes[index], let b = controlTimes[index] else {
                let who = [testTimes[index] == nil ? "test" : nil, controlTimes[index] == nil ? "control" : nil].compactMap { $0 }
                missing.append("\(percent)(\(who.joined(separator: "·")))")
                continue
            }
            let difference = (a - b) * 1000
            worst = max(worst, abs(difference))
            parts.append("\(percent) \(signedMilliseconds(difference))")
        }
        let limit = "기준 \(Int(ReleaseCriteria.reachToleranceMs))ms"
        if !missing.isEmpty {
            return VerdictItem(
                label: label, outcome: .different,
                detail: "닿지 못한 비율 \(missing.joined(separator: ", "))" + (parts.isEmpty ? "" : "; 도달 시각 차이 \(parts.joined(separator: " · "))ms") + " (\(limit))"
            )
        }
        return VerdictItem(
            label: label, outcome: worst <= ReleaseCriteria.reachToleranceMs + 1e-6 ? .same : .different,
            detail: "도달 시각 차이 \(parts.joined(separator: " · "))ms (최대 \(Int(worst.rounded()))ms, \(limit))"
        )
    }

    private static func milliseconds(_ seconds: TimeInterval) -> Int { Int((seconds * 1000).rounded()) }

    /// 부호를 붙인 ms(test − control). 0이면 +0
    private static func signedMilliseconds(_ ms: Double) -> String {
        let rounded = Int(ms.rounded())
        return rounded < 0 ? "−\(-rounded)" : "+\(rounded)"
    }

    private static func endItem(_ end: EndState, baseline: ReleaseBaseline) -> VerdictItem {
        let levelOK = abs(end.level - baseline.level) <= ReleaseCriteria.endNits
        let capOK = abs(end.cap - baseline.cap) <= ReleaseCriteria.endNits
        var detail = "level \(twoDecimals(end.level)) (B \(twoDecimals(baseline.level))), cap \(twoDecimals(end.cap)) (B \(twoDecimals(baseline.cap)))"
        var scaleOK = true
        if let scale = end.scale, let reference = baseline.scale {
            scaleOK = scale == reference
            detail += ", Brightness_Scale \(ReleaseSampleRow.integerOrPlain(scale)) (B \(ReleaseSampleRow.integerOrPlain(reference)))"
        } else {
            detail += ", Brightness_Scale 못 읽음(비교 안 함)"
        }
        return VerdictItem(label: "⑥ 끝 상태", outcome: levelOK && capOK && scaleOK ? .same : .different, detail: detail)
    }

    /// 전체 결론 한 줄
    /// - Parameter stopped: 끝까지 돌지 못한 이유. 끝까지 돌았으면 nil
    static func conclusion(_ verdicts: [RoundVerdict], requestedRounds: Int, stopped: String?) -> String {
        let differences = verdicts.flatMap { verdict in
            verdict.differences.map { "바퀴 \(verdict.round) \($0.label) (\($0.detail))" }
        }
        if !differences.isEmpty {
            return "다름: " + differences.joined(separator: "; ")
        }
        if stopped != nil || verdicts.count < requestedRounds {
            return "판정 못 함: \(requestedRounds)바퀴 중 \(verdicts.count)바퀴만 끝남" + (stopped.map { " (\($0))" } ?? "")
        }
        return confirmed
    }

    /// 램프 구간의 읽기 간격(ms): 중간값, 최대, 간격 수. 4ms 읽기가 실제로 됐는지 보려는 것이다.
    static func samplingGaps(_ traces: [RampTrace]) -> (median: Double, max: Double, count: Int)? {
        let gaps = traces.flatMap { trace in
            zip(trace.points, trace.points.dropFirst()).map { ($1.t - $0.t) * 1000 }
        }.sorted()
        guard let largest = gaps.last else { return nil }
        let middle = gaps.count / 2
        let median = gaps.count % 2 == 1 ? gaps[middle] : (gaps[middle - 1] + gaps[middle]) / 2
        return (median, largest, gaps.count)
    }
}

/// summary.txt와 터미널에 같이 쓰는 요약
struct ReleaseReport {
    var requestedRounds: Int
    var baseline: ReleaseBaseline?
    var targets: BoostTargets?
    var records: [RoundRecord]
    var notes: [String]
    var restoreNotes: [String]
    /// 끝난 방식(종료 사건 글과 코드)
    var ending: String
    /// 끝까지 돌지 못한 이유. 끝까지 돌았으면 nil
    var stopped: String?

    func render() -> String {
        var lines = ["direct-lab release-check 요약", "끝: \(ending)"]
        if let baseline {
            lines.append("기준 값 B: level \(twoDecimals(baseline.level))nit, cap \(twoDecimals(baseline.cap))nit, 슬라이더 \(baseline.slider), "
                + "Brightness_Scale \(baseline.scale.map(ReleaseSampleRow.integerOrPlain) ?? "못 읽음")")
        } else {
            lines.append("기준 값 B: 재기 전에 끝남")
        }
        if let targets {
            lines.append("부스트 목표: cap \(twoDecimals(targets.cap))nit, level \(twoDecimals(targets.level))nit")
            for note in targets.notes { lines.append("  \(note)") }
        }
        lines.append("판정 기준(Claude가 정한 값): \(ReleaseCriteria.text)")

        var verdicts: [RoundVerdict] = []
        if let baseline {
            for record in records {
                let verdict = ReleaseVerdict.judge(record, baseline: baseline)
                verdicts.append(verdict)
                lines.append("")
                lines.append("바퀴 \(record.round)")
                for item in verdict.items {
                    lines.append("  [\(item.outcome.rawValue)] \(item.label): \(item.detail)")
                }
            }
        }
        lines.append("")
        let traces = records.flatMap { [$0.controlDown, $0.controlUp, $0.testDown, $0.testUp] }
        if let gaps = ReleaseVerdict.samplingGaps(traces) {
            lines.append("읽기 간격(램프 구간): 중간값 \(twoDecimals(gaps.median))ms, 최대 \(twoDecimals(gaps.max))ms (간격 \(gaps.count)개)")
        }
        if !notes.isEmpty {
            lines.append("참고:")
            lines += notes.map { "  - \($0)" }
        }
        if !restoreNotes.isEmpty {
            lines.append("되돌리기:")
            lines += restoreNotes.map { "  - \($0)" }
        }
        lines.append("결론: \(ReleaseVerdict.conclusion(verdicts, requestedRounds: requestedRounds, stopped: stopped))")
        return lines.joined(separator: "\n")
    }
}
