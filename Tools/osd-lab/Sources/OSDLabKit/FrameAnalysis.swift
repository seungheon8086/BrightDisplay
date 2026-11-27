import CoreGraphics
import Foundation

/// `record`의 위치·크기 상수와 계산. 모두 창 목록 좌표(왼쪽 위 원점, y 아래로)다.
enum RecordGeometry {
    /// 기억한 창 틀 둘레 여백(pt). 지시문이 정함.
    static let regionMargin = 24.0
    /// 측정 마스크용 캡슐 크기. `docs/research/native-osd.md` 2절 1차 값(보이는 캡슐 305×65).
    /// 이후 앱 캡슐은 305×60으로 줄여 맞췄으므로 앱 OSD에는 마스크가 세로로 약간 어긋난다.
    static let capsuleSize = CGSize(width: 305, height: 65)
    /// 캡슐 가운데는 기억한 창 틀 가운데에서 이만큼 위다(`native-osd.md` 2절 offsetY −35).
    static let capsuleOffsetUp = 35.0

    /// 창 틀 둘레 여백을 더하고 정수 pt로 바깥쪽 맞춤한 뒤 화면 안으로 자른 영역. 1배 캡처가 화소 경계에 딱 맞게 정수로 맞춘다.
    static func region(around window: CGRect, within display: CGRect) -> CGRect? {
        guard let padded = RegionFrame.region(around: window, margin: regionMargin, within: display) else { return nil }
        let snapped = padded.integral.intersection(display)
        guard !snapped.isNull, snapped.width >= 1, snapped.height >= 1 else { return nil }
        return snapped
    }

    static func capsuleFrame(windowFrame: CGRect) -> CGRect {
        CGRect(
            x: windowFrame.midX - capsuleSize.width / 2,
            y: windowFrame.midY - capsuleOffsetUp - capsuleSize.height / 2,
            width: capsuleSize.width, height: capsuleSize.height
        )
    }
}

/// 영역 그림 안의 화소 사각형. 1배 캡처라 화소 = pt다.
struct PixelBox: Equatable, Sendable {
    let x: Int, y: Int, width: Int, height: Int
    var centerX: Double { Double(x) + Double(width) / 2 }
    var centerY: Double { Double(y) + Double(height) / 2 }
}

/// 유리 띠와 막대 띠의 화소 위치. 캡슐이 영역 밖으로 나가 비면 nil.
struct RecordMasks: Equatable, Sendable {
    let glass: PixelBox?
    let content: PixelBox?

    /// 유리 띠: 캡슐 위에서 8–16pt, 가로 25–85%(아이콘·막대가 없는 곳). 막대 띠: 캡슐 세로 가운데 ±3pt, 가로 40–85%.
    static func make(capsule: CGRect, region: CGRect, imageWidth: Int, imageHeight: Int) -> RecordMasks {
        let local = capsule.offsetBy(dx: -region.minX, dy: -region.minY)
        func box(x0: Double, x1: Double, y0: Double, y1: Double) -> PixelBox? {
            let left = max(Int(x0.rounded()), 0), right = min(Int(x1.rounded()), imageWidth)
            let top = max(Int(y0.rounded()), 0), bottom = min(Int(y1.rounded()), imageHeight)
            guard right > left, bottom > top else { return nil }
            return PixelBox(x: left, y: top, width: right - left, height: bottom - top)
        }
        let width = Double(local.width)
        return RecordMasks(
            glass: box(x0: Double(local.minX) + width * 0.25, x1: Double(local.minX) + width * 0.85,
                       y0: Double(local.minY) + 8, y1: Double(local.minY) + 16),
            content: box(x0: Double(local.minX) + width * 0.40, x1: Double(local.minX) + width * 0.85,
                         y0: Double(local.midY) - 3, y1: Double(local.midY) + 3)
        )
    }
}

/// 프레임 하나의 숫자. 모두 기준 배경과의 차이 Δ = 채널(R,G,B)별 |값 − 기준|의 최댓값(0–255)에서 나온다.
struct FrameMetrics: Equatable, Sendable {
    /// Δ > 8인 화소 수
    let changed: Int
    /// Δ > 8인 화소의 테두리 상자. 없으면 nil
    let box: PixelBox?
    /// 유리 띠 Δ 평균
    let glass: Double?
    /// 막대 띠 Δ 평균
    let content: Double?
    /// 유리 띠 밝기 대비(95백분위 − 5백분위)가 기준 배경의 같은 값의 몇 배인지. stripes가 아니면 nil
    let stripe: Double?
}

/// 기준 배경 하나를 잡고 프레임마다 숫자를 계산한다. 화면 없이 합성 그림으로 시험한다.
struct FrameAnalyzer: Sendable {
    static let changeThreshold = 8

    let baseline: PixelImage
    let masks: RecordMasks
    let stripes: Bool
    private let baselineContrast: Double?

    init(baseline: PixelImage, masks: RecordMasks, stripes: Bool) {
        self.baseline = baseline
        self.masks = masks
        self.stripes = stripes
        baselineContrast = (stripes ? masks.glass : nil).map { Self.contrast(of: baseline, in: $0) }
    }

    /// 그림 크기가 기준과 다르면 nil.
    func metrics(of image: PixelImage) -> FrameMetrics? {
        guard image.width == baseline.width, image.height == baseline.height else { return nil }
        let width = image.width, height = image.height
        var changed = 0
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        image.rgba.withUnsafeBufferPointer { current in
            baseline.rgba.withUnsafeBufferPointer { base in
                for y in 0..<height {
                    for x in 0..<width {
                        let i = (y * width + x) * 4
                        let d = max(abs(Int(current[i]) - Int(base[i])), abs(Int(current[i + 1]) - Int(base[i + 1])),
                                    abs(Int(current[i + 2]) - Int(base[i + 2])))
                        if d > Self.changeThreshold {
                            changed += 1
                            if x < minX { minX = x }
                            if x > maxX { maxX = x }
                            if y < minY { minY = y }
                            if y > maxY { maxY = y }
                        }
                    }
                }
            }
        }
        let box = maxX >= 0 ? PixelBox(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1) : nil

        var stripe: Double?
        if stripes, let glass = masks.glass, let baselineContrast, baselineContrast > 0 {
            stripe = Self.contrast(of: image, in: glass) / baselineContrast
        }
        return FrameMetrics(
            changed: changed, box: box,
            glass: masks.glass.map { meanDelta(of: image, in: $0) },
            content: masks.content.map { meanDelta(of: image, in: $0) },
            stripe: stripe
        )
    }

    private func meanDelta(of image: PixelImage, in box: PixelBox) -> Double {
        var total = 0
        image.rgba.withUnsafeBufferPointer { current in
            baseline.rgba.withUnsafeBufferPointer { base in
                for y in box.y..<(box.y + box.height) {
                    for x in box.x..<(box.x + box.width) {
                        let i = (y * image.width + x) * 4
                        total += max(abs(Int(current[i]) - Int(base[i])), abs(Int(current[i + 1]) - Int(base[i + 1])),
                                     abs(Int(current[i + 2]) - Int(base[i + 2])))
                    }
                }
            }
        }
        return Double(total) / Double(box.width * box.height)
    }

    /// 띠 안 밝기(0.2126 R + 0.7152 G + 0.0722 B)의 95백분위 − 5백분위. 히스토그램으로 센다.
    static func contrast(of image: PixelImage, in box: PixelBox) -> Double {
        var histogram = [Int](repeating: 0, count: 256)
        image.rgba.withUnsafeBufferPointer { pixels in
            for y in box.y..<(box.y + box.height) {
                for x in box.x..<(box.x + box.width) {
                    let i = (y * image.width + x) * 4
                    let luma = 0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])
                    histogram[min(max(Int(luma.rounded()), 0), 255)] += 1
                }
            }
        }
        let total = box.width * box.height
        func percentile(_ fraction: Double) -> Int {
            let target = Double(total) * fraction
            var running = 0
            for (value, count) in histogram.enumerated() {
                running += count
                if Double(running) >= target { return value }
            }
            return 255
        }
        return Double(percentile(0.95) - percentile(0.05))
    }
}

/// 기록이 끝난 뒤 숫자를 정규화한다: 가장 오래 유지된 일정 구간(머문 구간)의 중앙값을 1로 둔다.
enum RecordNormalization {
    /// 연속 두 프레임의 변화가 이 비율(큰 쪽 기준) 이내면 "일정"이다.
    static let stepTolerance = 0.02
    /// glass·content는 0(기준 배경과 같음)에서, stripe는 1(기준 배경과 같음)에서 이만큼 떨어져야 "0이 아닌 쪽"이다.
    static let deltaEpsilon = 0.5
    static let stripeEpsilon = 0.02

    struct Plateau: Equatable, Sendable {
        /// `values` 안의 위치 범위
        let range: Range<Int>
        /// 시간 가중 중앙값(`hold`로 가중)
        let median: Double
        /// 구간이 시작한 시각(ms): 첫 프레임의 시각
        let startMs: Double
        /// 구간이 끝난 시각(ms): 다음 프레임의 시각(마지막 프레임이면 기록 끝)
        let endMs: Double
        /// 구간 안 유지 시간(`hold`)의 합(ms)
        let durationMs: Double
    }

    /// 일정한 구간 가운데 **유지 시간이 가장 긴** 것.
    ///
    /// ScreenCaptureKit은 화면이 안 바뀌면 줄을 쓰지 않으므로(`.idle`) 프레임 수가 아니라 시간으로 잰다.
    /// 위치 i의 값은 `times[i+1]`까지(마지막은 `endMs`까지) 유지된다고 보고, `hold[i] = 다음 시각 − times[i]`.
    /// 1프레임 구간도 될 수 있다. `rest`(기준 배경일 때의 값)와 중앙값이 `epsilon`보다 가까운 구간, 유지 시간이 0인 구간은 뺀다.
    /// 길이가 같으면 앞의 것. nil 값은 구간을 끊는다. `values`와 `times` 길이가 다르거나 없으면 nil.
    static func plateau(_ values: [Double?], times: [Double], endMs: Double, rest: Double, epsilon: Double) -> Plateau? {
        guard values.count == times.count else { return nil }
        func hold(_ index: Int) -> Double {
            let next = index + 1 < times.count ? times[index + 1] : endMs
            return max(0, next - times[index])
        }
        var best: Plateau?
        var start = 0
        while start < values.count {
            guard let first = values[start] else { start += 1; continue }
            var end = start + 1
            var previous = first
            while end < values.count, let next = values[end], isSteady(previous, next) {
                previous = next
                end += 1
            }
            let run = start..<end
            let duration = run.reduce(0) { $0 + hold($1) }
            if duration > 0 {
                let weighted = run.compactMap { index in values[index].map { (value: $0, weight: hold(index)) } }
                let median = weightedMedian(weighted)
                if abs(median - rest) > epsilon, duration > (best?.durationMs ?? 0) {
                    best = Plateau(range: run, median: median, startMs: times[start],
                                   endMs: times[start] + duration, durationMs: duration)
                }
            }
            start = end
        }
        return best
    }

    /// 무게(유지 시간) 합의 절반에 처음 닿는 값. 무게 합이 0보다 클 때만 부른다.
    private static func weightedMedian(_ items: [(value: Double, weight: Double)]) -> Double {
        let sorted = items.sorted { $0.value < $1.value }
        let half = sorted.reduce(0) { $0 + $1.weight } / 2
        var running = 0.0
        for item in sorted {
            running += item.weight
            if running >= half { return item.value }
        }
        return sorted[sorted.count - 1].value
    }

    private static func isSteady(_ a: Double, _ b: Double) -> Bool {
        abs(a - b) <= stepTolerance * max(abs(a), abs(b))
    }

    /// glass·content: 머문 구간의 중앙값이 1
    static func scaled(_ values: [Double?], by plateau: Plateau?) -> [Double?] {
        guard let plateau, plateau.median != 0 else { return values.map { _ in nil } }
        return values.map { $0.map { $0 / plateau.median } }
    }

    /// stripe: 기준 배경(1) → 1, 머문 구간 → 0
    static func stripeScaled(_ values: [Double?], by plateau: Plateau?) -> [Double?] {
        guard let plateau, plateau.median != 1 else { return values.map { _ in nil } }
        return values.map { $0.map { ($0 - plateau.median) / (1 - plateau.median) } }
    }
}

/// 프레임 하나의 줄(`frames.csv`). 정규화한 값은 기록이 끝난 뒤 채운다.
struct RecordFrameRow: Equatable, Sendable {
    var tMs: Double
    var index: Int
    var metrics: FrameMetrics
    var glassN: Double?
    var contentN: Double?
    var stripeN: Double?
    /// 달라진 프레임 그림 파일 이름. 없으면 빈 글
    var png: String = ""

    static let columns = ["t_ms", "frame", "changed", "bx", "by", "bw", "bh", "cx", "cy", "glass", "content", "stripe",
                          "glassN", "contentN", "stripeN", "png"]

    var csv: String {
        func number(_ value: Double?, _ places: Int) -> String { value.map { String(format: "%.\(places)f", $0) } ?? "" }
        let box = metrics.box
        return EventLog.csvLine([
            RecordFormat.ms(tMs), String(index), String(metrics.changed),
            box.map { String($0.x) } ?? "", box.map { String($0.y) } ?? "", box.map { String($0.width) } ?? "", box.map { String($0.height) } ?? "",
            box.map { String(format: "%.1f", $0.centerX) } ?? "", box.map { String(format: "%.1f", $0.centerY) } ?? "",
            number(metrics.glass, 3), number(metrics.content, 3), number(metrics.stripe, 4),
            number(glassN, 4), number(contentN, 4), number(stripeN, 4), png,
        ])
    }

    /// 세 숫자를 정규화해 `glassN`·`contentN`·`stripeN`을 채운다. 각 숫자의 머문 구간이 다를 수 있다. 쓴 구간을 돌려준다.
    /// `endMs`는 기록이 끝난 시각(마지막 프레임이 거기까지 유지된다고 본다).
    static func normalize(_ rows: inout [RecordFrameRow], endMs: Double) -> (glass: RecordNormalization.Plateau?, content: RecordNormalization.Plateau?, stripe: RecordNormalization.Plateau?) {
        let times = rows.map(\.tMs)
        let glass = RecordNormalization.plateau(rows.map(\.metrics.glass), times: times, endMs: endMs, rest: 0, epsilon: RecordNormalization.deltaEpsilon)
        let content = RecordNormalization.plateau(rows.map(\.metrics.content), times: times, endMs: endMs, rest: 0, epsilon: RecordNormalization.deltaEpsilon)
        let stripe = RecordNormalization.plateau(rows.map(\.metrics.stripe), times: times, endMs: endMs, rest: 1, epsilon: RecordNormalization.stripeEpsilon)
        let glassN = RecordNormalization.scaled(rows.map(\.metrics.glass), by: glass)
        let contentN = RecordNormalization.scaled(rows.map(\.metrics.content), by: content)
        let stripeN = RecordNormalization.stripeScaled(rows.map(\.metrics.stripe), by: stripe)
        for index in rows.indices {
            rows[index].glassN = glassN[index]
            rows[index].contentN = contentN[index]
            rows[index].stripeN = stripeN[index]
        }
        return (glass, content, stripe)
    }
}
