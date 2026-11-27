import Foundation

/// 키 사건 하나(기록 시작을 0으로 한 ms).
struct RecordKeyEvent: Equatable, Sendable {
    let tMs: Double
    let event: BrightnessKeyEvent

    /// 눌림이고 자동 반복이 아닌 것
    var isPress: Bool { event.state == .down && !event.isRepeat }
}

/// 창 목록에서 OSD 창이 보인 구간(onscreen이고 알파가 0보다 큼). 기록 시작 때 이미 떠 있던 창은 나타남이 아니라서 세지 않는다.
struct AppearanceSpan: Equatable, Sendable {
    let id: UInt32
    let startMs: Double
    /// 보이지 않게 된(또는 목록에서 없어진) 첫 표본의 시각. 기록이 끝날 때까지 보이면 nil
    let endMs: Double?
}

struct RecordSummaryInput: Sendable {
    var seconds: Double
    var stripes: Bool
    var frames: [RecordFrameRow]
    var windowSamples: [WindowSample]
    var windowPollTimes: [Double]
    var keys: [RecordKeyEvent]
    /// "지금 밝기 키를 누르라"를 낸 시각
    var readyMs: Double
    /// 기록이 끝난 시각
    var endMs: Double
    var tapPlacement: String?
    var tapReenabledMs: [Double]
    var idleFrames: Int
    var mismatchedFrames: Int
    var pngCount: Int
    var pngLimitReached: Bool
    /// glass 정규화에 쓴 머문 구간(`frames` 안의 위치)
    var glassPlateau: RecordNormalization.Plateau?
    var contentPlateau: RecordNormalization.Plateau? = nil
    var stripePlateau: RecordNormalization.Plateau? = nil
    /// CGEvent 시각 − 콜백 시각의 중앙값(ms). 키 사건이 없으면 nil
    var keyClockOffsetMs: Double?
}

/// `summary.txt`와 터미널에 낼 숫자 요약. 숫자만 내고 해석(곡선 맞추기 등)은 하지 않는다.
enum RecordSummary {
    /// 나타남 구간 앞뒤로 프레임을 묶는 여유(ms). Claude가 정함: 프레임이 창 목록 표본보다 조금 먼저일 수 있다.
    static let frameLeadMs = 50.0
    static let frameTailMs = 100.0
    /// 창이 보이기 전 이 시간(ms) 안의 키 눌림을 그 나타남의 키로 본다. Claude가 정함.
    static let keyLookbackMs = 1000.0
    static let keySlackMs = 20.0
    static let levels = [0.1, 0.5, 0.9]

    // MARK: 나타남 구간

    /// 창마다 표본을 시간순으로 보며 보이기 시작한 때와 보이지 않게 된 때를 찾는다.
    static func spans(samples: [WindowSample], pollTimes: [Double]) -> [AppearanceSpan] {
        let firstPoll = pollTimes.first
        var byID: [UInt32: [WindowSample]] = [:]
        for sample in samples { byID[sample.id, default: []].append(sample) }
        var spans: [AppearanceSpan] = []
        for (id, list) in byID {
            var visible = false
            var openStart: Double?
            for (index, sample) in list.enumerated() {
                if index == 0, sample.tMs == firstPoll, sample.isVisible {
                    visible = true  // 기록 시작 때 이미 떠 있던 창
                    continue
                }
                if sample.isVisible, !visible {
                    visible = true
                    openStart = sample.tMs
                } else if !sample.isVisible, visible {
                    visible = false
                    if let start = openStart { spans.append(AppearanceSpan(id: id, startMs: start, endMs: sample.tMs)) }
                    openStart = nil
                }
            }
            if let start = openStart { spans.append(AppearanceSpan(id: id, startMs: start, endMs: nil)) }
        }
        return spans.sorted { $0.startMs != $1.startMs ? $0.startMs < $1.startMs : $0.id < $1.id }
    }

    // MARK: 요약

    static func lines(_ input: RecordSummaryInput) -> [String] {
        var out: [String] = []
        let spans = spans(samples: input.windowSamples, pollTimes: input.windowPollTimes)
        out.append("record \(trim(input.seconds))초\(input.stripes ? " stripes" : ""): 나타남 구간 \(spans.count)개 (시각은 기록 시작이 0인 ms)")

        if spans.isEmpty {
            out.append("창 목록에서 OSD 창이 나타난 구간이 없다(기록 시작 때 이미 떠 있던 창은 세지 않는다).")
            if let first = input.frames.first(where: { $0.metrics.changed > 0 }) {
                out.append("  그래도 화면은 바뀌었다: 처음 달라진 프레임 \(ms(first.tMs)), 마지막 \(ms(input.frames.last { $0.metrics.changed > 0 }?.tMs))")
            }
        }
        for (index, span) in spans.enumerated() {
            let next = index + 1 < spans.count ? spans[index + 1] : nil
            out += spanLines(number: index + 1, span: span, next: next, input: input)
        }
        out += overallLines(input)
        return out
    }

    private static func spanLines(number: Int, span: AppearanceSpan, next: AppearanceSpan?, input: RecordSummaryInput) -> [String] {
        var out: [String] = []
        let spanEnd = span.endMs ?? input.endMs
        out.append("[나타남 \(number)] 창 \(span.id): \(ms(span.startMs)) ~ \(span.endMs.map(ms) ?? "기록 끝까지")")

        // 키
        let presses = input.keys.filter(\.isPress)
        let chosen = presses.last { $0.tMs <= span.startMs + keySlackMs && $0.tMs >= span.startMs - keyLookbackMs }
        out.append("  키 눌림: " + (chosen.map { "\(ms($0.tMs)) (창 목록에서 처음 본 때보다 \(trim(span.startMs - $0.tMs, places: 1)) ms 앞)" }
            ?? "없음(\(trim(keyLookbackMs))ms 안에 눌림 기록 없음\(input.tapPlacement == nil ? ", 키 탭 없음" : ""))"))
        out.append("  창 목록에서 처음 본 시각: \(ms(span.startMs))")

        // 이 구간의 프레임
        var upper = spanEnd + frameTailMs
        if let next { upper = min(upper, next.startMs - frameLeadMs) }
        let lower = span.startMs - frameLeadMs
        let positions = input.frames.indices.filter { input.frames[$0].tMs >= lower && input.frames[$0].tMs <= upper }
        let frames = positions.map { input.frames[$0] }
        let changedFrames = frames.filter { $0.metrics.changed > 0 }
        out.append("  처음 달라진 프레임: \(ms(changedFrames.first?.tMs)) (이 구간 프레임 \(frames.count)장)")

        // 나타남·사라짐 (glassN 기준)
        let withGlass = frames.filter { $0.glassN != nil }
        if withGlass.isEmpty {
            out.append("  glassN 없음(일정한 구간을 못 찾았거나 프레임이 없다)")
        } else {
            let appear = levels.map { level -> String in
                guard let frame = withGlass.first(where: { ($0.glassN ?? 0) >= level }) else { return "\(trim(level)) 못 넘음" }
                return "\(trim(level)) → \(ms(frame.tMs)) (contentN \(num(frame.contentN)))"
            }
            out.append("  나타남(glassN이 처음 넘은 시각): " + appear.joined(separator: ", "))
            let disappear = levels.reversed().map { level -> String in
                guard let last = frames.lastIndex(where: { ($0.glassN ?? 0) >= level }) else { return "\(trim(level)) 못 넘음" }
                guard last + 1 < frames.count else { return "\(trim(level)) 밑으로 안 내려감" }
                let frame = frames[last + 1]
                return "\(trim(level)) 밑 → \(ms(frame.tMs)) (contentN \(num(frame.contentN)))"
            }
            out.append("  사라짐(glassN이 마지막으로 내려간 시각): " + disappear.joined(separator: ", "))
        }
        out.append("  마지막으로 달라진 프레임: \(ms(changedFrames.last?.tMs)), 창 목록에서 내려간 시각: \(span.endMs.map(ms) ?? "기록 끝까지 보임")")

        // 상자
        if input.stripes {
            let stripeN = frames.compactMap(\.stripeN)
            if let first = frames.first(where: { $0.stripeN != nil }), let last = frames.last(where: { $0.stripeN != nil }) {
                out.append("  stripeN(흐림, 1 = 기준 배경 → 0 = 머문 구간): 처음 \(num(first.stripeN)) (\(ms(first.tMs))), 마지막 \(num(last.stripeN)) (\(ms(last.tMs))), 최솟값 \(num(stripeN.min())), 최댓값 \(num(stripeN.max()))")
            } else {
                out.append("  stripeN 없음")
            }
        }
        out.append("  상자(영역 기준 pt): " + boxLine(first: changedFrames.first?.metrics.box, plateauFrames: positions, input: input))

        // 창 알파
        let during = input.windowSamples.filter { $0.id == span.id && $0.tMs >= span.startMs && (span.endMs == nil || $0.tMs < span.endMs!) }
        if let minimum = during.map(\.alpha).min() {
            let notOne = during.filter { $0.alpha != 1 }.count
            out.append("  창 알파: 최솟값 \(String(format: "%.3f", minimum)), 1이 아닌 표본 \(notOne) / \(during.count)")
        } else {
            out.append("  창 알파: 표본 없음")
        }

        // 다른 키
        let others = presses.filter { $0 != chosen && $0.tMs >= span.startMs - keyLookbackMs && $0.tMs <= spanEnd }
        let repeats = input.keys.filter { $0.event.state == .down && $0.event.isRepeat && $0.tMs >= span.startMs && $0.tMs <= spanEnd }.count
        out.append("  구간 안의 다른 키 눌림: " + (others.isEmpty ? "없음" : others.map { "\($0.event.key.rawValue) \(ms($0.tMs))" }.joined(separator: ", "))
            + (repeats > 0 ? " (자동 반복 \(repeats)건)" : ""))
        return out
    }

    private static func boxLine(first: PixelBox?, plateauFrames positions: [Int], input: RecordSummaryInput) -> String {
        guard let first else { return "달라진 프레임 없음" }
        let firstText = "처음 \(first.width)×\(first.height) 가운데 (\(trim(first.centerX, places: 1)), \(trim(first.centerY, places: 1)))"
        guard let plateau = input.glassPlateau else { return firstText + ", 머문 구간 없음" }
        let inRange = positions.filter { plateau.range.contains($0) }
        guard !inRange.isEmpty, let box = input.frames[inRange[inRange.count / 2]].metrics.box else { return firstText + ", 머문 구간 상자 없음" }
        return firstText + ", 머문 구간 \(box.width)×\(box.height) 가운데 (\(trim(box.centerX, places: 1)), \(trim(box.centerY, places: 1)))"
            + ", 차이 크기 (\(signed(Double(first.width - box.width))), \(signed(Double(first.height - box.height)))) 위치 (\(signed(first.centerX - box.centerX, places: 1)), \(signed(first.centerY - box.centerY, places: 1)))"
    }

    private static func overallLines(_ input: RecordSummaryInput) -> [String] {
        var out = ["[전체]"]
        let times = input.frames.map(\.tMs)
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        let burst = gaps.filter { $0 <= 100 }
        out.append("  완성 프레임 \(input.frames.count)장, 바뀌지 않음(idle) \(input.idleFrames)번, 크기 다른 프레임 \(input.mismatchedFrames)장")
        out.append("  프레임 간격: 중앙값 \(ms(median(gaps))), 최대 \(ms(gaps.max())); 100ms 이하 간격만: 중앙값 \(ms(median(burst))), 최대 \(ms(burst.max())) (\(burst.count)개)")
        out.append("  " + plateauLine("glass", input.glassPlateau, places: 3))
        if let content = input.contentPlateau { out.append("  " + plateauLine("content", content, places: 3)) }
        if let stripe = input.stripePlateau { out.append("  " + plateauLine("stripe", stripe, places: 4)) }
        let pollGaps = zip(input.windowPollTimes.dropFirst(), input.windowPollTimes).map { $0 - $1 }
        out.append("  창 목록 표본 \(input.windowPollTimes.count)개, 간격: 중앙값 \(ms(median(pollGaps))), 최대 \(ms(pollGaps.max()))")
        out.append("  키 탭: " + (input.tapPlacement ?? "없음(입력 모니터링 권한이 없어 키 시각을 못 남김)")
            + (input.tapReenabledMs.isEmpty ? "" : ", 꺼져서 다시 켠 때 \(input.tapReenabledMs.map(ms).joined(separator: ", "))"))
        if let offset = input.keyClockOffsetMs {
            out.append("  CGEvent 시각 − 콜백 시각 중앙값 \(trim(offset, places: 2)) ms (0에 가까우면 같은 시계. 키 시각은 콜백에서 읽은 값)")
        }
        let early = input.keys.filter { $0.tMs < input.readyMs && $0.event.state == .down }
        if !early.isEmpty {
            out.append("  준비 중 눌림: \(early.map { "\($0.event.key.rawValue) \(ms($0.tMs))" }.joined(separator: ", ")) (\"지금 눌러라\"는 \(ms(input.readyMs)))")
        }
        out.append("  그림(PNG): \(input.pngCount)장" + (input.pngLimitReached ? " (한도 \(RecordLimits.maxPNG)장을 넘어 그 뒤 달라진 프레임은 그림을 남기지 않았다)" : ""))
        return out
    }

    /// 정규화에 쓴 머문 구간 한 줄
    private static func plateauLine(_ name: String, _ plateau: RecordNormalization.Plateau?, places: Int) -> String {
        guard let plateau else { return "머문 구간(\(name)): 없음" }
        return "머문 구간(\(name)): \(ms(plateau.startMs)) ~ \(ms(plateau.endMs)), 값 \(String(format: "%.\(places)f", plateau.median)), 유지 \(ms(plateau.durationMs))"
    }

    // MARK: 글

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }

    private static func ms(_ value: Double?) -> String { value.map { "\(RecordFormat.ms($0)) ms" } ?? "없음" }
    private static func num(_ value: Double?) -> String { value.map { String(format: "%.3f", $0) } ?? "없음" }
    private static func trim(_ value: Double, places: Int = 2) -> String {
        var text = String(format: "%.\(places)f", value)
        while text.contains("."), text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
    private static func signed(_ value: Double, places: Int = 0) -> String { String(format: "%+.\(places)f", value) }
}

enum RecordLimits {
    /// 메모리에 둘 달라진 프레임 그림의 최대 장수. 지시문이 정함.
    static let maxPNG = 600
}
