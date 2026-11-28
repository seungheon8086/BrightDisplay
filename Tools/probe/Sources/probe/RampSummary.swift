import Foundation

/// `summary.txt`와 터미널에 내는 요약 글. 숫자만 쓰고 해석은 하지 않는다. (#88)
struct RampSummary {
    let analysis: RampAnalysis
    let sampling: RampSamplingStats
    let keyCounts: RampKeyCounts
    let keyTapPlacement: String?
    let logLineCount: Int?
    let logNote: String?
    let folderPath: String
    let seconds: Double

    func lines() -> [String] {
        var out: [String] = []
        out.append("# probe ramp 요약 (기록 \(Self.ms(seconds * 1000)) ms)")
        out.append("")
        out.append("## 변화 구간 (\(analysis.segments.count)개)")
        out.append("레벨이 \(Self.ms(rampQuietBefore)) ms 넘게 그대로였다가 바뀐 때부터, 다시 \(Self.ms(rampQuietAfter)) ms 넘게 그대로일 때까지")
        if analysis.segments.isEmpty { out.append("없음") }
        for (number, segment) in analysis.segments.enumerated() {
            out.append("")
            out += Self.lines(for: segment, number: number + 1)
        }
        if analysis.strayChanges > 0 {
            out.append("")
            out.append("구간에 들지 않은 변화: \(analysis.strayChanges)회 (앞 변화와의 간격이 \(Self.ms(rampQuietAfter))–\(Self.ms(rampQuietBefore)) ms이거나, 기록 시작 \(Self.ms(rampQuietBefore)) ms 안)")
        }

        out.append("")
        out.append("## 키마다 (눌림 뒤 처음 레벨이 바뀔 때까지, \(Self.ms(rampKeyDelayLimit)) ms 안)")
        if analysis.keyDelays.isEmpty { out.append("눌림 없음") }
        for item in analysis.keyDelays {
            let kind = "\(Self.keyName(item.key.key)) 눌림\(item.key.isRepeat ? "(반복)" : "")"
            let delay = item.delayMs.map { "\(Self.ms($0)) ms" } ?? "변화 없음"
            out.append("t=\(Self.ms(item.key.tMs)) ms  \(kind)  \(delay)")
        }

        out.append("")
        out.append("## 전체")
        out.append("레벨 읽기 표본: \(sampling.sampleCount)개")
        out.append("읽기 간격: 중앙값 \(Self.opt(sampling.intervalMedianMs)) ms · 99백분위 \(Self.opt(sampling.intervalP99Ms)) ms · 최대 \(Self.opt(sampling.intervalMaxMs)) ms · \(Self.ms(rampTrustedInterval)) ms 넘은 표본 \(sampling.slowIntervalCount)개")
        out.append("한 번 읽는 데 걸린 시간: 중앙값 \(Self.opt(sampling.readMedianMs)) ms · 최대 \(Self.opt(sampling.readMaxMs)) ms")
        if let keyTapPlacement {
            out.append("키 탭: \(keyTapPlacement)")
            out.append("올림 키: \(Self.text(keyCounts.up))")
            out.append("내림 키: \(Self.text(keyCounts.down))")
            if keyCounts.tapReenabled > 0 { out.append("탭이 꺼져 다시 켠 횟수: \(keyCounts.tapReenabled)") }
        } else {
            out.append("키 시각 없음(입력 모니터링 권한)")
        }
        if let logLineCount { out.append("통합 로그: \(logLineCount)줄") } else { out.append("통합 로그 없음") }
        if let logNote { out.append(logNote) }
        out.append("기록 폴더: \(folderPath)")
        return out
    }

    // MARK: 글자

    private static func lines(for segment: RampSegment, number: Int) -> [String] {
        var out: [String] = []
        out.append("### 구간 \(number)")
        out.append("시작 \(ms(segment.startMs)) ms · 끝 \(ms(segment.endMs)) ms · 걸린 시간 \(ms(segment.durationMs)) ms")
        out.append("레벨 \(nits(segment.startNits)) → \(nits(segment.endNits)) nit · 바뀐 횟수 \(segment.changeCount)")
        out.append("변화 사이 간격: 중앙값 \(opt(segment.gapMedianMs)) ms · 최대 \(opt(segment.gapMaxMs)) ms")
        out.append("멈춤(\(ms(rampPauseThreshold)) ms 넘게 안 바뀐 곳): \(segment.pauseCount)번 · 가장 긴 멈춤 \(opt(segment.longestPauseMs)) ms")
        if segment.directionChanged {
            out.append("방향 바뀜 (오르내림이 섞여 도달 시각은 비움)")
        } else {
            let reached = RampAnalysis.reachPercents.map { percent in
                "\(percent)% \(segment.reachMs[percent].map { ms($0) } ?? "-")"
            }
            out.append("도달 시각(구간 시작 기준 ms): " + reached.joined(separator: " · "))
        }
        if let key = segment.precedingKey {
            out.append("직전 키: \(keyName(key.key)) 눌림\(key.isRepeat ? "(반복)" : "") · 지연 \(ms(key.delayMs)) ms")
        } else {
            out.append("직전 키: \(ms(rampLookback)) ms 안에 없음")
        }
        out.append("구간 안 키 눌림: \(segment.keyPressCount)번")
        if let slider = segment.slider {
            let from = slider.from.map { String($0) } ?? "?"
            out.append("슬라이더(구간 시작 \(ms(rampLookback)) ms 전부터): \(from) → \(slider.to) (\(slider.changes)번 읽힘)")
        } else {
            out.append("슬라이더: 변화 없음")
        }
        return out
    }

    private static func text(_ count: RampKeyCounts.Count) -> String {
        "눌림 \(count.press) · 반복 \(count.repeatPress) · 뗌 \(count.release)"
    }

    private static func keyName(_ key: RampKey) -> String {
        key == .up ? "올림" : "내림"
    }

    static func ms(_ value: Double) -> String { String(format: "%.1f", value) }
    private static func nits(_ value: Double) -> String { String(format: "%.2f", value) }
    private static func opt(_ value: Double?) -> String { value.map { ms($0) } ?? "-" }
}
