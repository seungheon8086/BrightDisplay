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

/// 같음 기준(nit). Claude가 정한 값이다. 요약에 같이 적는다.
enum ReleaseCriteria {
    static let holdNits: Double = 1
    static let firstChangeNits: Double = 3
    static let curveNits: Double = 5
    static let endNits: Double = 1
    /// 곡선을 비교하는 구간(첫 변화부터, 초)
    static let curveWindow: TimeInterval = 0.4

    static let text = "① B에서 1nit 안이면 유지(정보, 실패 아님) · ② 첫 변화 3nit · "
        + "③ 곡선: 첫 변화 시각에 맞춘 최대 차이(0–400ms, level·cap), 기준 max(5nit, control끼리 최대 차이) · "
        + "④ 끝 값 level·cap 1nit · ⑤ 올림에 ②–④와 같은 기준 · ⑥ level·cap은 B와 1nit, Brightness_Scale은 같은 값(읽었을 때) · "
        + "시작 지연은 정보로만 적는다"
}

/// 같은 실행의 control 곡선끼리 비교한 최대 차이(nit). 램프 시작 시각이 흔들려서 생기는 차이를 재는 값이다.
/// 짝이 없으면(1바퀴) nil.
struct ControlJitter: Equatable, Sendable {
    var down: Double?
    var up: Double?

    static let none = ControlJitter(down: nil, up: nil)
}

/// 곡선 판정에 쓰는 기준과 그 출처
struct CurveTolerance: Equatable, Sendable {
    var nits: Double
    /// 항목 detail에 적는 말: "5nit" 또는 "control끼리 최대 X.XXnit"
    var source: String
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

    /// 부른 뒤 레벨이 처음 바뀐 값. 안 바뀌었으면 nil
    static func firstChange(_ trace: RampTrace) -> Double? {
        trace.points.first { $0.t >= 0 && $0.level != trace.start.level }?.level
    }

    /// 부른 뒤 레벨이 처음 바뀐 시각(부른 때부터 초). 안 바뀌었으면 nil
    static func firstChangeTime(_ trace: RampTrace) -> TimeInterval? {
        trace.points.first { $0.t >= 0 && $0.level != trace.start.level }?.t
    }

    /// 같은 시각으로 보는 오차(초). 시각을 옮기면(`t - 첫 변화 시각`) 같은 시각이 부동소수점 오차로 어긋날 수 있어 둔다.
    private static let sameInstant: TimeInterval = 1e-9

    /// 시각 t의 값. 그 시각 또는 그 전의 마지막 점이고, 점이 없으면 `start`다(읽은 값을 다음 읽기까지 유지).
    static func value(of trace: RampTrace, at t: TimeInterval) -> LevelCap {
        var current = trace.start
        for point in trace.points {
            guard point.t <= t + sameInstant else { break }
            current = LevelCap(level: point.level, cap: point.cap)
        }
        return current
    }

    /// 첫 변화 시각을 0으로 옮긴 곡선. 안 바뀌었으면 nil.
    /// 첫 변화 전 점은 `t`가 음수가 되지만, 값이 `start`와 같아서 비교에 영향이 없다.
    static func alignedToFirstChange(_ trace: RampTrace) -> RampTrace? {
        guard let origin = firstChangeTime(trace) else { return nil }
        return RampTrace(start: trace.start, points: trace.points.map {
            TracePoint(t: $0.t - origin, level: $0.level, cap: $0.cap)
        })
    }

    /// 두 곡선을 그대로(시각을 맞추지 않고) 비교한 최대 차이(0–window). 두 곡선의 모든 읽은 시각에서 비교한다.
    static func curveDifference(_ a: RampTrace, _ b: RampTrace, window: TimeInterval = ReleaseCriteria.curveWindow) -> LevelCap {
        let times = Set([0] + (a.points + b.points).map(\.t).filter { $0 >= 0 && $0 <= window }).sorted()
        var worst = LevelCap(level: 0, cap: 0)
        for t in times {
            let left = value(of: a, at: t)
            let right = value(of: b, at: t)
            worst.level = max(worst.level, abs(left.level - right.level))
            worst.cap = max(worst.cap, abs(left.cap - right.cap))
        }
        return worst
    }

    /// 첫 변화 시각에 맞춘 최대 차이. 한쪽이라도 안 바뀌었으면 맞출 시각이 없어 부른 시각 기준으로 비교한다(`aligned == false`).
    static func alignedCurveDifference(_ a: RampTrace, _ b: RampTrace) -> (difference: LevelCap, aligned: Bool) {
        if let left = alignedToFirstChange(a), let right = alignedToFirstChange(b) {
            return (curveDifference(left, right), true)
        }
        return (curveDifference(a, b), false)
    }

    /// control 곡선끼리 모든 짝(i < j)을 첫 변화에 맞춰 비교한 최대 차이(level·cap 중 큰 쪽). 곡선이 둘보다 적으면 nil
    static func maxPairwiseDifference(_ traces: [RampTrace]) -> Double? {
        guard traces.count >= 2 else { return nil }
        var worst = 0.0
        for i in traces.indices {
            for j in traces.indices where j > i {
                let difference = alignedCurveDifference(traces[i], traces[j]).difference
                worst = max(worst, difference.level, difference.cap)
            }
        }
        return worst
    }

    static func controlJitter(_ records: [RoundRecord]) -> ControlJitter {
        ControlJitter(
            down: maxPairwiseDifference(records.map(\.controlDown)),
            up: maxPairwiseDifference(records.map(\.controlUp))
        )
    }

    /// 곡선 기준: `max(5nit, control끼리 최대 차이)`
    static func curveTolerance(jitter: Double?) -> CurveTolerance {
        if let jitter, jitter > ReleaseCriteria.curveNits {
            return CurveTolerance(nits: jitter, source: "control끼리 최대 \(twoDecimals(jitter))nit")
        }
        return CurveTolerance(nits: ReleaseCriteria.curveNits, source: "\(twoDecimals(ReleaseCriteria.curveNits))nit")
    }

    /// 마지막으로 읽은 값(1초 뒤)
    static func endValue(_ trace: RampTrace) -> LevelCap {
        trace.points.last.map { LevelCap(level: $0.level, cap: $0.cap) } ?? trace.start
    }

    /// hold 동안 B에서 가장 많이 벗어난 값(level·cap 중 큰 쪽). 기록이 없으면 nil
    static func holdDeviation(_ points: [TracePoint], baseline: ReleaseBaseline) -> Double? {
        points.map { max(abs($0.level - baseline.level), abs($0.cap - baseline.cap)) }.max()
    }

    /// - Parameter jitter: 실행 전체의 control끼리 흔들림. 바퀴 하나만으로는 구할 수 없어 바깥에서 넘긴다.
    ///   안 넘기면(`.none`) 곡선 기준은 5nit다.
    static func judge(_ record: RoundRecord, baseline: ReleaseBaseline, jitter: ControlJitter = .none) -> RoundVerdict {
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
            labels: RampLabels(firstChange: "② 내림 첫 변화", curve: "③ 내림 곡선", delay: "③ 내림 시작 지연", end: "④ 내림 끝 값"),
            test: record.testDown, control: record.controlDown, curveTolerance: curveTolerance(jitter: jitter.down)
        )
        items += rampItems(
            labels: RampLabels(firstChange: "⑤ 올림 첫 변화", curve: "⑤ 올림 곡선", delay: "⑤ 올림 시작 지연", end: "⑤ 올림 끝 값"),
            test: record.testUp, control: record.controlUp, curveTolerance: curveTolerance(jitter: jitter.up)
        )
        items.append(endItem(record.end, baseline: baseline))
        return RoundVerdict(round: record.round, items: items)
    }

    private struct RampLabels {
        var firstChange: String
        var curve: String
        var delay: String
        var end: String
    }

    private static func rampItems(labels: RampLabels, test: RampTrace, control: RampTrace, curveTolerance: CurveTolerance) -> [VerdictItem] {
        var items: [VerdictItem] = []

        let testFirst = firstChange(test)
        let controlFirst = firstChange(control)
        switch (testFirst, controlFirst) {
        case (nil, nil):
            items.append(VerdictItem(label: labels.firstChange, outcome: .same, detail: "둘 다 안 바뀜"))
        case (let a?, let b?):
            let difference = abs(a - b)
            items.append(VerdictItem(
                label: labels.firstChange, outcome: difference <= ReleaseCriteria.firstChangeNits ? .same : .different,
                detail: "test \(twoDecimals(a)) / control \(twoDecimals(b)), 차이 \(twoDecimals(difference))nit (기준 \(twoDecimals(ReleaseCriteria.firstChangeNits)))"
            ))
        default:
            items.append(VerdictItem(
                label: labels.firstChange, outcome: .different,
                detail: "test \(testFirst.map(twoDecimals) ?? "안 바뀜") / control \(controlFirst.map(twoDecimals) ?? "안 바뀜")"
            ))
        }

        let curve = alignedCurveDifference(test, control)
        let worst = max(curve.difference.level, curve.difference.cap)
        let origin = curve.aligned ? "첫 변화부터" : "부른 시각부터(첫 변화 없음)"
        items.append(VerdictItem(
            label: labels.curve, outcome: worst <= curveTolerance.nits ? .same : .different,
            detail: "최대 차이 level \(twoDecimals(curve.difference.level)) · cap \(twoDecimals(curve.difference.cap))nit "
                + "(\(origin) 0–\(Int(ReleaseCriteria.curveWindow * 1000))ms, 기준 \(curveTolerance.source))"
        ))

        items.append(startDelayItem(label: labels.delay, test: firstChangeTime(test), control: firstChangeTime(control)))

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

    /// 부른 뒤 첫 변화까지 걸린 시간. 곡선 판정에서 빠진 "늦게 시작함"을 정보로 남긴다(결론에 넣지 않는다).
    private static func startDelayItem(label: String, test: TimeInterval?, control: TimeInterval?) -> VerdictItem {
        func milliseconds(_ seconds: TimeInterval) -> String { "\(Int((seconds * 1000).rounded()))ms" }
        let detail: String
        switch (test, control) {
        case (let a?, let b?):
            detail = "test \(milliseconds(a)) / control \(milliseconds(b)), 차이 \(milliseconds(abs(a - b)))"
        case (nil, nil):
            detail = "둘 다 안 바뀜"
        default:
            detail = "test \(test.map(milliseconds) ?? "안 바뀜") / control \(control.map(milliseconds) ?? "안 바뀜")"
        }
        return VerdictItem(label: label, outcome: .info, detail: detail)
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

    private static func jitterText(_ value: Double?, rounds: Int) -> String {
        value.map { "최대 \(twoDecimals($0))nit" } ?? "\(rounds)바퀴라 구하지 않음"
    }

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

        let jitter = ReleaseVerdict.controlJitter(records)
        if !records.isEmpty {
            lines.append("control끼리 흔들림(곡선 기준에 쓴 값): 내림 \(Self.jitterText(jitter.down, rounds: records.count)), "
                + "올림 \(Self.jitterText(jitter.up, rounds: records.count))")
        }

        var verdicts: [RoundVerdict] = []
        if let baseline {
            for record in records {
                let verdict = ReleaseVerdict.judge(record, baseline: baseline, jitter: jitter)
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
