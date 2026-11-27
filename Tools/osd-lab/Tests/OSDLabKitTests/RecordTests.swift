import CoreGraphics
import Foundation
import Testing
@testable import OSDLabKit

// MARK: - 도우미

private func solid(_ width: Int, _ height: Int, _ value: UInt8) -> PixelImage {
    PixelImage(width: width, height: height, fill: (value, value, value, 255))!
}

/// 사각형 안 화소를 `base`와 `color`를 `opacity`만큼 섞은 값으로 바꾼다(opacity 1이면 `color`).
private func paint(_ image: PixelImage, x: Int, y: Int, width: Int, height: Int, color: UInt8, opacity: Double = 1) -> PixelImage {
    var rgba = image.rgba
    for row in y..<(y + height) {
        for column in x..<(x + width) {
            let i = (row * image.width + column) * 4
            for channel in 0..<3 {
                let mixed = Double(rgba[i + channel]) * (1 - opacity) + Double(color) * opacity
                rgba[i + channel] = UInt8(mixed.rounded())
            }
        }
    }
    return PixelImage(width: image.width, height: image.height, rgba: rgba)!
}

/// 세로 흑백 줄무늬(주기 16pt: 검정 8, 흰색 8)
private func stripes(_ width: Int, _ height: Int) -> PixelImage {
    var rgba = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let value: UInt8 = StripePattern.isBlack(x: Double(x)) ? 0 : 255
            let i = (y * width + x) * 4
            rgba[i] = value; rgba[i + 1] = value; rgba[i + 2] = value; rgba[i + 3] = 255
        }
    }
    return PixelImage(width: width, height: height, rgba: rgba)!
}

/// 줄무늬를 가운데 회색 쪽으로 `keep`만큼만 남긴다(1 = 그대로, 0 = 완전히 흐림).
private func blurred(_ image: PixelImage, keep: Double) -> PixelImage {
    var rgba = image.rgba
    for i in stride(from: 0, to: rgba.count, by: 4) {
        for channel in 0..<3 {
            rgba[i + channel] = UInt8((127.5 + (Double(rgba[i + channel]) - 127.5) * keep).rounded())
        }
    }
    return PixelImage(width: image.width, height: image.height, rgba: rgba)!
}

// MARK: - 명령 해석

@Suite("record 명령 해석")
struct RecordCommandTests {
    @Test("기본: 5초, stripes 없음")
    func defaults() {
        #expect(LabCommand.parse("record") == .success(.record(seconds: 5, stripes: false)))
    }

    @Test("옵션 순서는 상관없다", arguments: [
        ("record 4", 4.0, false),
        ("record stripes", 5.0, true),
        ("record 4 stripes", 4.0, true),
        ("record stripes 4", 4.0, true),
        ("RECORD Stripes 1", 1.0, true),
        ("record 15", 15.0, false),
        ("record 2.5", 2.5, false),
    ])
    func orders(line: String, seconds: Double, stripes: Bool) {
        #expect(LabCommand.parse(line) == .success(.record(seconds: seconds, stripes: stripes)))
    }

    @Test("거부: 같은 옵션 두 번, 모르는 낱말, 범위 밖, NaN·무한대", arguments: [
        "record stripes stripes", "record 4 5", "record 4 stripes 5", "record foo", "record stripes foo",
        "record 0.9", "record 16", "record 0", "record -3", "record nan", "record inf", "record -inf", "record infinity",
    ])
    func rejects(line: String) {
        guard case .failure = LabCommand.parse(line) else {
            Issue.record("받아 버림: \(line)")
            return
        }
    }
}

// MARK: - 키 사건 풀이

@Suite("밝기 키 사건 풀이")
struct BrightnessKeyDecoderTests {
    @Test("올림·내림, 눌림·뗌 (key-lab 실측 값: docs/research/brightness-keys.md §5.2)")
    func pressAndRelease() {
        #expect(BrightnessKeyDecoder.decode(subtype: 8, data1: 0x20a00) == BrightnessKeyEvent(key: .up, state: .down, isRepeat: false))
        #expect(BrightnessKeyDecoder.decode(subtype: 8, data1: 0x20b00) == BrightnessKeyEvent(key: .up, state: .up, isRepeat: false))
        #expect(BrightnessKeyDecoder.decode(subtype: 8, data1: 0x30a00) == BrightnessKeyEvent(key: .down, state: .down, isRepeat: false))
        #expect(BrightnessKeyDecoder.decode(subtype: 8, data1: 0x30b00) == BrightnessKeyEvent(key: .down, state: .up, isRepeat: false))
    }

    @Test("반복 비트")
    func autoRepeat() {
        #expect(BrightnessKeyDecoder.decode(subtype: 8, data1: 0x20a01) == BrightnessKeyEvent(key: .up, state: .down, isRepeat: true))
    }

    @Test("다른 키·다른 하위 종류·알 수 없는 상태는 버린다")
    func discards() {
        #expect(BrightnessKeyDecoder.decode(subtype: 8, data1: 0x00a00) == nil)  // 소리 키(0)
        #expect(BrightnessKeyDecoder.decode(subtype: 8, data1: 0x100a00) == nil)  // 키보드 조명 등 다른 키 종류
        #expect(BrightnessKeyDecoder.decode(subtype: 7, data1: 0x20a00) == nil)  // 보조 마우스 버튼 하위 종류
        #expect(BrightnessKeyDecoder.decode(subtype: 8, data1: 0x20c00) == nil)  // 눌림도 뗌도 아닌 상태
        #expect(BrightnessKeyDecoder.decode(subtype: 8, data1: 0) == nil)
    }
}

// MARK: - 줄무늬

@Suite("줄무늬 무늬")
struct StripePatternTests {
    @Test("주기 16pt: 검정 8, 흰색 8")
    func period() {
        #expect(StripePattern.isBlack(x: 0))
        #expect(StripePattern.isBlack(x: 7.9))
        #expect(!StripePattern.isBlack(x: 8))
        #expect(!StripePattern.isBlack(x: 15.9))
        #expect(StripePattern.isBlack(x: 16))
        #expect(StripePattern.isBlack(x: 160))
    }
}

// MARK: - 위치 계산

@Suite("record 위치 계산")
struct RecordGeometryTests {
    private let display = CGRect(x: 0, y: 0, width: 1728, height: 1117)

    @Test("영역 = 창 틀 둘레 24pt, 화면 밖은 화면 안으로 자른다")
    func region() throws {
        let window = CGRect(x: 1354, y: 33, width: 367, height: 154)
        let region = try #require(RecordGeometry.region(around: window, within: display))
        #expect(region == CGRect(x: 1330, y: 9, width: 398, height: 202))  // 오른쪽은 1728에서 잘림
        let top = try #require(RecordGeometry.region(around: CGRect(x: 100, y: 10, width: 300, height: 100), within: display))
        #expect(top.minY == 0)
    }

    @Test("영역은 정수 pt로 바깥쪽 맞춤")
    func integral() throws {
        let region = try #require(RecordGeometry.region(around: CGRect(x: 100.4, y: 50.6, width: 300.2, height: 100.1), within: display))
        #expect(region.minX == region.minX.rounded() && region.minY == region.minY.rounded())
        #expect(region.width == region.width.rounded() && region.height == region.height.rounded())
        #expect(region.contains(CGRect(x: 76.4, y: 26.6, width: 348.2, height: 148.1)))
    }

    @Test("화면과 안 겹치면 nil")
    func outside() {
        #expect(RecordGeometry.region(around: CGRect(x: 5000, y: 5000, width: 10, height: 10), within: display) == nil)
    }

    @Test("캡슐 틀: 창 틀 가운데에서 위로 35pt, 305×65")
    func capsule() {
        let capsule = RecordGeometry.capsuleFrame(windowFrame: CGRect(x: 1354, y: 33, width: 367, height: 154))
        #expect(capsule == CGRect(x: 1385, y: 42.5, width: 305, height: 65))
    }

    @Test("마스크: 유리 띠는 위에서 8–16pt·가로 25–85%, 막대 띠는 세로 가운데 ±3pt·가로 40–85%")
    func masks() {
        let masks = RecordMasks.make(capsule: CGRect(x: 50, y: 40, width: 305, height: 65), region: CGRect(x: 0, y: 0, width: 400, height: 200),
                                     imageWidth: 400, imageHeight: 200)
        #expect(masks.glass == PixelBox(x: 126, y: 48, width: 183, height: 8))
        #expect(masks.content == PixelBox(x: 172, y: 70, width: 137, height: 6))
    }

    @Test("마스크: 영역 밖이면 nil, 영역 오프셋을 뺀다")
    func masksClipped() {
        let off = RecordMasks.make(capsule: CGRect(x: 1000, y: 1000, width: 305, height: 65), region: CGRect(x: 0, y: 0, width: 400, height: 200),
                                   imageWidth: 400, imageHeight: 200)
        #expect(off.glass == nil && off.content == nil)
        let shifted = RecordMasks.make(capsule: CGRect(x: 150, y: 140, width: 305, height: 65), region: CGRect(x: 100, y: 100, width: 400, height: 200),
                                       imageWidth: 400, imageHeight: 200)
        #expect(shifted.glass == PixelBox(x: 126, y: 48, width: 183, height: 8))
    }
}

// MARK: - 프레임 숫자

@Suite("프레임 숫자")
struct FrameAnalyzerTests {
    private let width = 400, height = 200
    private var masks: RecordMasks {
        RecordMasks.make(capsule: CGRect(x: 50, y: 40, width: 305, height: 65), region: CGRect(x: 0, y: 0, width: 400, height: 200),
                         imageWidth: 400, imageHeight: 200)
    }

    @Test("같은 그림이면 모두 0, 상자 없음")
    func identical() throws {
        let base = solid(width, height, 100)
        let metrics = try #require(FrameAnalyzer(baseline: base, masks: masks, stripes: false).metrics(of: base))
        #expect(metrics.changed == 0)
        #expect(metrics.box == nil)
        #expect(metrics.glass == 0 && metrics.content == 0)
        #expect(metrics.stripe == nil)
    }

    @Test("사각형: changed와 테두리 상자")
    func rectangle() throws {
        let base = solid(width, height, 100)
        let frame = paint(base, x: 20, y: 30, width: 40, height: 10, color: 200)
        let metrics = try #require(FrameAnalyzer(baseline: base, masks: masks, stripes: false).metrics(of: frame))
        #expect(metrics.changed == 400)
        #expect(metrics.box == PixelBox(x: 20, y: 30, width: 40, height: 10))
        #expect(metrics.box?.centerX == 40 && metrics.box?.centerY == 35)
    }

    @Test("Δ가 8 이하인 변화는 세지 않는다 (경계: 8은 안 셈, 9는 셈)")
    func threshold() throws {
        let base = solid(width, height, 100)
        let analyzer = FrameAnalyzer(baseline: base, masks: masks, stripes: false)
        #expect(try #require(analyzer.metrics(of: paint(base, x: 0, y: 0, width: 5, height: 5, color: 108))).changed == 0)
        #expect(try #require(analyzer.metrics(of: paint(base, x: 0, y: 0, width: 5, height: 5, color: 109))).changed == 25)
    }

    @Test("채널 하나만 달라도 Δ는 채널별 차이의 최댓값")
    func channelMax() throws {
        let base = solid(width, height, 100)
        var rgba = base.rgba
        rgba[2] = 200  // 첫 화소의 파랑만 +100
        let frame = PixelImage(width: width, height: height, rgba: rgba)!
        #expect(try #require(FrameAnalyzer(baseline: base, masks: masks, stripes: false).metrics(of: frame)).changed == 1)
    }

    @Test("반투명 사각형: glass는 섞은 비율에 비례한다")
    func glassProportional() throws {
        let base = solid(width, height, 100)
        let analyzer = FrameAnalyzer(baseline: base, masks: masks, stripes: false)
        var glass: [Double] = []
        for opacity in [0.2, 0.4, 0.8] {
            // 캡슐 전체를 덮는 반투명 흰색
            let frame = paint(base, x: 50, y: 40, width: 305, height: 65, color: 255, opacity: opacity)
            glass.append(try #require(analyzer.metrics(of: frame)?.glass))
        }
        #expect(abs(glass[0] - 31) <= 0.5)  // 155 × 0.2
        #expect(abs(glass[1] / glass[0] - 2) < 0.05)
        #expect(abs(glass[2] / glass[0] - 4) < 0.05)
    }

    @Test("content는 막대 띠만, glass는 유리 띠만 잰다")
    func bands() throws {
        let base = solid(width, height, 100)
        let analyzer = FrameAnalyzer(baseline: base, masks: masks, stripes: false)
        // 막대 띠(y 70–75)만 바뀜
        let barOnly = try #require(analyzer.metrics(of: paint(base, x: 172, y: 70, width: 137, height: 6, color: 200)))
        #expect(barOnly.content == 100)
        #expect(barOnly.glass == 0)
        // 유리 띠(y 48–55)만 바뀜
        let glassOnly = try #require(analyzer.metrics(of: paint(base, x: 126, y: 48, width: 183, height: 8, color: 200)))
        #expect(glassOnly.glass == 100)
        #expect(glassOnly.content == 0)
    }

    @Test("줄무늬: 그대로면 1, 흐릴수록 0에 가까워진다")
    func stripeDecreasesWithBlur() throws {
        let base = stripes(width, height)
        let analyzer = FrameAnalyzer(baseline: base, masks: masks, stripes: true)
        let same = try #require(analyzer.metrics(of: base)?.stripe)
        let half = try #require(analyzer.metrics(of: blurred(base, keep: 0.5))?.stripe)
        let heavy = try #require(analyzer.metrics(of: blurred(base, keep: 0.1))?.stripe)
        let flat = try #require(analyzer.metrics(of: blurred(base, keep: 0))?.stripe)
        #expect(same == 1)
        #expect(abs(half - 0.5) < 0.03)
        #expect(heavy < half && heavy < 0.15)
        #expect(flat == 0)
    }

    @Test("stripes가 아니거나 기준 배경에 대비가 없으면 stripe는 nil")
    func stripeNil() throws {
        let base = solid(width, height, 100)
        #expect(try #require(FrameAnalyzer(baseline: base, masks: masks, stripes: true).metrics(of: base)).stripe == nil)
        let striped = stripes(width, height)
        #expect(try #require(FrameAnalyzer(baseline: striped, masks: masks, stripes: false).metrics(of: striped)).stripe == nil)
    }

    @Test("크기가 다른 그림은 nil")
    func sizeMismatch() {
        let analyzer = FrameAnalyzer(baseline: solid(width, height, 100), masks: masks, stripes: false)
        #expect(analyzer.metrics(of: solid(width - 1, height, 100)) == nil)
    }
}

// MARK: - 정규화

@Suite("정규화")
struct RecordNormalizationTests {
    /// 프레임 간격이 일정한 시각 (i * step)
    private func even(_ count: Int, step: Double = 8) -> [Double] { (0..<count).map { Double($0) * step } }

    @Test("유지 시간이 가장 긴 0이 아닌 구간을 찾는다 (더 긴 0 구간은 뺀다)")
    func plateauFound() throws {
        let values: [Double?] = [0, 0, 0, 0, 0, 0, 0, 0, 10, 20, 30, 30.3, 30.4, 30.5, 30.4, 20, 10, 0]
        let plateau = try #require(RecordNormalization.plateau(values, times: even(18), endMs: 144, rest: 0, epsilon: 0.5))
        #expect(plateau.range == 10..<15)
        #expect(plateau.median == 30.4)
        #expect(plateau.startMs == 80)
        #expect(plateau.endMs == 120)
        #expect(plateau.durationMs == 40)
    }

    @Test("변화가 2%를 넘으면 구간이 끊긴다")
    func stepTolerance() throws {
        // 30 → 30.6은 2% 이내, 30.6 → 31.3은 2%를 넘음. 앞 구간이 20ms, 뒤 구간이 16ms
        let values: [Double?] = [30, 30.6, 31.3, 31.4]
        let plateau = try #require(RecordNormalization.plateau(values, times: [0, 10, 20, 28], endMs: 36, rest: 0, epsilon: 0.5))
        #expect(plateau.range == 0..<2)
        #expect(plateau.durationMs == 20)
    }

    @Test("실제 스트림 모양: 머무는 동안 줄이 없어도 1프레임 구간이 머문 구간이 된다 (사라짐 꼬리에 속지 않는다)")
    func realStreamShape() throws {
        var values: [Double?] = [0]
        var times: [Double] = [0]
        // 나타남 10프레임(8ms 간격): 3.5, 7, …, 35
        for k in 1...10 { values.append(3.5 * Double(k)); times.append(8 * Double(k)) }
        // 머문 값 한 프레임, 다음 프레임까지 1100ms
        values.append(40); times.append(88)
        // 사라짐 30프레임: 앞 20프레임은 30에서 2.0까지 빠르게(단계마다 12%), 꼬리 10프레임은 2.0에서 2% 이내로 천천히 줄어듦
        for j in 0..<20 { values.append(30 * pow(2.0 / 30.0, Double(j) / 20)); times.append(1188 + 8 * Double(j)) }
        for k in 0..<10 { values.append(2.0 * pow(0.997, Double(k))); times.append(1188 + 8 * Double(20 + k)) }
        let endMs = times.last! + 8

        // 꼬리는 프레임이 10개로 가장 많지만 유지 시간은 80ms뿐이다
        let tail = try #require(RecordNormalization.plateau(Array(values[32...]), times: Array(times[32...]), endMs: endMs, rest: 0, epsilon: 0.5))
        #expect(tail.range.count == 10)
        #expect(tail.durationMs == 80)

        let plateau = try #require(RecordNormalization.plateau(values, times: times, endMs: endMs, rest: 0, epsilon: 0.5))
        #expect(plateau.range == 11..<12)
        #expect(plateau.median == 40)
        #expect(abs(plateau.durationMs - 1100) < 0.001)
        #expect(plateau.startMs == 88)
        #expect(plateau.endMs == 1188)
    }

    @Test("짧고 촘촘한 구간보다 긴 1프레임 구간이 이긴다")
    func longSingleFrameWins() throws {
        let values: [Double?] = [10, 10, 10, 10, 50, 100]
        let plateau = try #require(RecordNormalization.plateau(values, times: [0, 8, 16, 24, 32, 532], endMs: 540, rest: 0, epsilon: 0.5))
        #expect(plateau.range == 4..<5)
        #expect(plateau.durationMs == 500)
    }

    @Test("유지 시간이 같으면 앞의 구간")
    func tie() throws {
        let values: [Double?] = [10, 10, 50, 20, 20]
        let plateau = try #require(RecordNormalization.plateau(values, times: even(5), endMs: 40, rest: 0, epsilon: 0.5))
        #expect(plateau.range == 0..<2)
    }

    @Test("마지막 프레임은 endMs까지 유지된다")
    func lastFrameHoldsUntilEnd() throws {
        let values: [Double?] = [0, 0, 40]
        let plateau = try #require(RecordNormalization.plateau(values, times: [0, 8, 16], endMs: 616, rest: 0, epsilon: 0.5))
        #expect(plateau.range == 2..<3)
        #expect(plateau.startMs == 16)
        #expect(plateau.endMs == 616)
        #expect(plateau.durationMs == 600)
        // 기록이 마지막 프레임 시각에 끝나면 유지 시간이 0이라 구간이 아니다
        #expect(RecordNormalization.plateau(values, times: [0, 8, 16], endMs: 16, rest: 0, epsilon: 0.5) == nil)
    }

    @Test("rest 근처 구간(기준 배경이 오래 유지)은 뺀다")
    func restIsExcluded() throws {
        let glass = try #require(RecordNormalization.plateau([0, 40], times: [0, 1000], endMs: 1008, rest: 0, epsilon: 0.5))
        #expect(glass.range == 1..<2)
        #expect(glass.durationMs == 8)
        // stripe는 1이 기준 배경
        let stripe = try #require(RecordNormalization.plateau([1.0, 0.2], times: [0, 1000], endMs: 1008, rest: 1, epsilon: 0.02))
        #expect(stripe.range == 1..<2)
        #expect(RecordNormalization.plateau([0, 0.001], times: [0, 1000], endMs: 1008, rest: 0, epsilon: 0.5) == nil)
    }

    @Test("nil 값은 구간을 끊는다. 값이 없거나 길이가 다르면 nil")
    func none() throws {
        // nil이 없으면 0..<6이 하나로 이어져 48ms가 되지만, 끊겨서 뒤 구간(24ms)이 이긴다
        let values: [Double?] = [10, 10, nil, 10, 10, 10]
        let plateau = try #require(RecordNormalization.plateau(values, times: even(6), endMs: 48, rest: 0, epsilon: 0.5))
        #expect(plateau.range == 3..<6)
        #expect(plateau.durationMs == 24)

        #expect(RecordNormalization.plateau([nil, nil], times: [0, 8], endMs: 16, rest: 0, epsilon: 0.5) == nil)
        #expect(RecordNormalization.plateau([0, 0, 0], times: even(3), endMs: 24, rest: 0, epsilon: 0.5) == nil)
        #expect(RecordNormalization.plateau([], times: [], endMs: 0, rest: 0, epsilon: 0.5) == nil)
        #expect(RecordNormalization.plateau([10, 10, 10], times: [0, 8], endMs: 24, rest: 0, epsilon: 0.5) == nil)
        #expect(RecordNormalization.scaled([1, 2], by: nil) == [nil, nil])
    }

    @Test("값은 유지 시간으로 가중한 중앙값")
    func weightedMedian() throws {
        // 그냥 중앙값이면 10.1. 900ms 유지된 10이 이긴다
        let values: [Double?] = [10, 10.1, 10.15]
        let plateau = try #require(RecordNormalization.plateau(values, times: [0, 900, 910], endMs: 920, rest: 0, epsilon: 0.5))
        #expect(plateau.range == 0..<3)
        #expect(plateau.median == 10)
        #expect(plateau.durationMs == 920)
    }

    @Test("glass·content는 머문 구간 중앙값이 1, stripe는 기준 배경 1 → 머문 구간 0")
    func normalizedRows() throws {
        func row(_ index: Int, glass: Double, content: Double, stripe: Double) -> RecordFrameRow {
            RecordFrameRow(tMs: Double(index) * 8, index: index,
                           metrics: FrameMetrics(changed: 1, box: nil, glass: glass, content: content, stripe: stripe))
        }
        var rows = [
            row(0, glass: 0, content: 0, stripe: 1),
            row(1, glass: 20, content: 10, stripe: 0.6),
            row(2, glass: 40, content: 20, stripe: 0.3),
            row(3, glass: 40.2, content: 20.1, stripe: 0.2),
            row(4, glass: 40.0, content: 20.0, stripe: 0.2),
            row(5, glass: 40.1, content: 20.05, stripe: 0.201),
            row(6, glass: 10, content: 5, stripe: 0.7),
            row(7, glass: 0, content: 0, stripe: 1),
        ]
        let plateaus = RecordFrameRow.normalize(&rows, endMs: 64)
        #expect(plateaus.glass?.range == 2..<6)
        #expect(plateaus.glass?.durationMs == 32)
        #expect(plateaus.content?.range == 2..<6)
        #expect(plateaus.stripe?.range == 3..<6)
        #expect(abs(try #require(rows[3].glassN) - 1.0) < 0.01)
        #expect(rows[0].glassN == 0)
        #expect(abs(try #require(rows[1].glassN) - 0.5) < 0.01)
        #expect(abs(try #require(rows[3].contentN) - 1.0) < 0.01)
        #expect(abs(try #require(rows[3].stripeN)) < 0.01)
        #expect(rows[0].stripeN == 1)
        #expect(abs(try #require(rows[1].stripeN) - 0.5) < 0.01)  // (0.6 − 0.2) / 0.8
    }

    @Test("normalize는 기록 끝 시각을 넘겨 마지막 프레임의 유지 시간을 잰다")
    func normalizeUsesEndMs() throws {
        func row(_ index: Int, _ t: Double, glass: Double) -> RecordFrameRow {
            RecordFrameRow(tMs: t, index: index, metrics: FrameMetrics(changed: 1, box: nil, glass: glass, content: nil, stripe: nil))
        }
        var rows = [row(0, 0, glass: 0), row(1, 8, glass: 20), row(2, 16, glass: 40)]
        let plateaus = RecordFrameRow.normalize(&rows, endMs: 1016)
        #expect(plateaus.glass?.range == 2..<3)
        #expect(plateaus.glass?.durationMs == 1000)
        #expect(rows[2].glassN == 1)
        #expect(rows[1].glassN == 0.5)
        #expect(plateaus.content == nil)
    }
}

// MARK: - 창 목록 줄 쓰기 규칙

@Suite("창 목록 기록 규칙")
struct WindowLoggerTests {
    private let region = CGRect(x: 0, y: 0, width: 500, height: 300)

    private func entry(id: UInt32, pid: Int32 = 5, layer: Int = 101, frame: CGRect = CGRect(x: 100, y: 50, width: 300, height: 60),
                       alpha: Double = 1, onscreen: Bool = true) -> WindowEntry {
        WindowEntry(id: id, ownerName: "MenuBarAgent", ownerPID: pid, layer: layer, frame: frame, alpha: alpha, isOnscreen: onscreen)
    }

    @Test("바뀔 때만 쓴다: seen → change(알파) → change(onscreen) → gone")
    func writesOnlyOnChange() {
        var logger = WindowLogger(region: region, ownPID: 1)
        logger.ingest([], tMs: 0)
        logger.ingest([entry(id: 10, alpha: 0.5)], tMs: 8)
        logger.ingest([entry(id: 10, alpha: 0.5)], tMs: 16)  // 같음
        logger.ingest([entry(id: 10, alpha: 1)], tMs: 24)
        logger.ingest([entry(id: 10, alpha: 1)], tMs: 32)  // 같음
        logger.ingest([entry(id: 10, alpha: 1, onscreen: false)], tMs: 40)
        logger.ingest([], tMs: 48)
        #expect(logger.rows.map(\.kind) == [.seen, .change, .change, .gone])
        #expect(logger.rows.map(\.tMs) == [8, 24, 40, 48])
        #expect(logger.pollTimes == [0, 8, 16, 24, 32, 40, 48])
        // 표본은 바뀌지 않은 것도 담는다: 보인 5번 + 없어짐 1번
        #expect(logger.samples.count == 6)
        #expect(logger.samples.last?.isGone == true)
    }

    @Test("틀이나 레이어가 바뀌어도 change")
    func frameAndLayer() {
        var logger = WindowLogger(region: region, ownPID: 1)
        logger.ingest([entry(id: 10)], tMs: 0)
        logger.ingest([entry(id: 10, frame: CGRect(x: 100.5, y: 50, width: 300, height: 60))], tMs: 8)
        logger.ingest([entry(id: 10, layer: 102, frame: CGRect(x: 100.5, y: 50, width: 300, height: 60))], tMs: 16)
        #expect(logger.rows.map(\.kind) == [.seen, .change, .change])
    }

    @Test("대상이 아닌 창은 쓰지 않는다: 레이어 0, 우리 프로세스, 영역 밖")
    func filters() {
        var logger = WindowLogger(region: region, ownPID: 1)
        logger.ingest([
            entry(id: 11, layer: 0), entry(id: 12, pid: 1), entry(id: 13, frame: CGRect(x: 1000, y: 1000, width: 100, height: 50)),
            entry(id: 14),
        ], tMs: 0)
        #expect(logger.rows.map(\.entry.id) == [14])
    }

    @Test("같은 창을 다시 쓰는 앱 OSD: 새 창이 아니어도 onscreen·알파 변화로 나타남과 사라짐이 잡힌다")
    func reusedWindow() {
        var logger = WindowLogger(region: region, ownPID: 1)
        logger.ingest([entry(id: 10, alpha: 0, onscreen: false)], tMs: 0)
        logger.ingest([entry(id: 10, alpha: 0, onscreen: true)], tMs: 8)
        logger.ingest([entry(id: 10, alpha: 0.6, onscreen: true)], tMs: 16)
        logger.ingest([entry(id: 10, alpha: 0, onscreen: false)], tMs: 24)
        #expect(logger.rows.map(\.kind) == [.seen, .change, .change, .change])
        let spans = RecordSummary.spans(samples: logger.samples, pollTimes: logger.pollTimes)
        #expect(spans == [AppearanceSpan(id: 10, startMs: 16, endMs: 24)])
    }

    @Test("CSV 줄은 12칸")
    func csv() {
        let row = WindowLogRow(tMs: 12.34, kind: .seen, entry: entry(id: 10, alpha: 0.5))
        #expect(WindowLogRow.columns.count == 12)
        #expect(row.csv == "12.3,seen,10,MenuBarAgent,5,101,100.00,50.00,300.00,60.00,0.500,1")
    }
}

// MARK: - 요약 구간 나누기

@Suite("요약")
struct RecordSummaryTests {
    private func sample(_ t: Double, id: UInt32 = 7, alpha: Double = 1, onscreen: Bool = true, gone: Bool = false) -> WindowSample {
        WindowSample(tMs: t, id: id, alpha: alpha, isOnscreen: onscreen, isGone: gone)
    }

    private func frame(_ t: Double, _ index: Int, glassN: Double?, changed: Int = 10, box: PixelBox? = PixelBox(x: 10, y: 10, width: 300, height: 60)) -> RecordFrameRow {
        var row = RecordFrameRow(tMs: t, index: index, metrics: FrameMetrics(changed: changed, box: box, glass: nil, content: nil, stripe: nil))
        row.glassN = glassN
        row.contentN = glassN.map { $0 / 2 }
        return row
    }

    /// 창 7이 100ms에 나타나 1650ms에 사라지는 한 번. 창 9는 기록 시작부터 떠 있다.
    private var input: RecordSummaryInput {
        var samples = [sample(0, id: 9)]
        samples += [sample(100, alpha: 0.3), sample(108, alpha: 0.3), sample(116, alpha: 0.3), sample(124)]
        samples += [sample(700), sample(1640), sample(1650, onscreen: false)]
        samples += [sample(1658, id: 9)]
        let glass: [(Double, Double)] = [
            (90, 0), (110, 0.05), (120, 0.3), (130, 0.55), (140, 0.8), (150, 0.95), (160, 1.0),
            (1600, 1.0), (1620, 0.8), (1640, 0.45), (1660, 0.08), (1680, 0),
        ]
        let frames = glass.enumerated().map { frame($0.element.0, $0.offset, glassN: $0.element.1, changed: $0.element.1 == 0 ? 0 : 10) }
        return RecordSummaryInput(
            seconds: 4, stripes: false, frames: frames, windowSamples: samples,
            windowPollTimes: [0, 8, 100, 700, 1650, 1658], keys: [
                RecordKeyEvent(tMs: 95, event: BrightnessKeyEvent(key: .up, state: .down, isRepeat: false)),
                RecordKeyEvent(tMs: 180, event: BrightnessKeyEvent(key: .up, state: .up, isRepeat: false)),
                RecordKeyEvent(tMs: 700, event: BrightnessKeyEvent(key: .up, state: .down, isRepeat: false)),
                RecordKeyEvent(tMs: 800, event: BrightnessKeyEvent(key: .up, state: .down, isRepeat: true)),
            ],
            readyMs: 50, endMs: 4000, tapPlacement: "cghidEventTap", tapReenabledMs: [], idleFrames: 3, mismatchedFrames: 0,
            pngCount: 11, pngLimitReached: false, glassPlateau: nil, keyClockOffsetMs: -0.2
        )
    }

    @Test("[전체]에 정규화에 쓴 머문 구간을 한 줄로 낸다")
    func plateauLines() {
        var withPlateau = input
        withPlateau.glassPlateau = RecordNormalization.Plateau(range: 6..<7, median: 41.25, startMs: 160, endMs: 1600, durationMs: 1440)
        let text = RecordSummary.lines(withPlateau).joined(separator: "\n")
        #expect(text.contains("머문 구간(glass): 160.0 ms ~ 1600.0 ms, 값 41.250, 유지 1440.0 ms"))
        #expect(!text.contains("머문 구간(content)"))
        #expect(!text.contains("머문 구간(stripe)"))

        withPlateau.contentPlateau = RecordNormalization.Plateau(range: 7..<8, median: 20.5, startMs: 1600, endMs: 1620, durationMs: 20)
        withPlateau.stripePlateau = RecordNormalization.Plateau(range: 6..<7, median: 0.2, startMs: 160, endMs: 1600, durationMs: 1440)
        let both = RecordSummary.lines(withPlateau).joined(separator: "\n")
        #expect(both.contains("머문 구간(content): 1600.0 ms ~ 1620.0 ms, 값 20.500, 유지 20.0 ms"))
        #expect(both.contains("머문 구간(stripe): 160.0 ms ~ 1600.0 ms, 값 0.2000, 유지 1440.0 ms"))

        #expect(RecordSummary.lines(input).joined(separator: "\n").contains("머문 구간(glass): 없음"))
    }

    @Test("나타남 구간: 이미 떠 있던 창은 세지 않는다")
    func spansIgnorePreexisting() {
        let spans = RecordSummary.spans(samples: input.windowSamples, pollTimes: input.windowPollTimes)
        #expect(spans == [AppearanceSpan(id: 7, startMs: 100, endMs: 1650)])
    }

    @Test("끝까지 보이면 endMs는 nil, 목록에서 없어져도 끝난다")
    func spanEnds() {
        let still = RecordSummary.spans(samples: [sample(0, id: 1, onscreen: false), sample(8, id: 1)], pollTimes: [0, 8])
        #expect(still == [AppearanceSpan(id: 1, startMs: 8, endMs: nil)])
        let gone = RecordSummary.spans(samples: [sample(0, id: 1, onscreen: false), sample(8, id: 1), sample(16, id: 1, gone: true)], pollTimes: [0, 8, 16])
        #expect(gone == [AppearanceSpan(id: 1, startMs: 8, endMs: 16)])
    }

    @Test("한 창이 여러 번 나타나면 구간이 여럿")
    func twoAppearances() {
        let samples = [sample(0, onscreen: false), sample(8), sample(16, onscreen: false), sample(24), sample(32, alpha: 0)]
        let spans = RecordSummary.spans(samples: samples, pollTimes: [0, 8, 16, 24, 32])
        #expect(spans == [AppearanceSpan(id: 7, startMs: 8, endMs: 16), AppearanceSpan(id: 7, startMs: 24, endMs: 32)])
    }

    @Test("glassN이 0.1·0.5·0.9를 처음 넘은 시각과 마지막으로 내려간 시각")
    func crossingTimes() {
        let text = RecordSummary.lines(input).joined(separator: "\n")
        #expect(text.contains("0.1 → 120.0 ms"))
        #expect(text.contains("0.5 → 130.0 ms"))
        #expect(text.contains("0.9 → 150.0 ms"))
        #expect(text.contains("0.9 밑 → 1620.0 ms"))
        #expect(text.contains("0.5 밑 → 1640.0 ms"))
        #expect(text.contains("0.1 밑 → 1660.0 ms"))
        // 같은 때 contentN(여기서는 glassN의 절반)
        #expect(text.contains("0.5 → 130.0 ms (contentN 0.275)"))
    }

    @Test("키 눌림, 처음 달라진 프레임, 창 목록 시각, 알파, 다른 키")
    func otherNumbers() {
        let text = RecordSummary.lines(input).joined(separator: "\n")
        #expect(text.contains("나타남 구간 1개"))
        #expect(text.contains("키 눌림: 95.0 ms"))
        #expect(text.contains("창 목록에서 처음 본 시각: 100.0 ms"))
        #expect(text.contains("처음 달라진 프레임: 110.0 ms"))
        #expect(text.contains("마지막으로 달라진 프레임: 1660.0 ms, 창 목록에서 내려간 시각: 1650.0 ms"))
        #expect(text.contains("창 알파: 최솟값 0.300, 1이 아닌 표본 3 / 6"))
        #expect(text.contains("구간 안의 다른 키 눌림: up 700.0 ms (자동 반복 1건)"))
        #expect(text.contains("키 탭: cghidEventTap"))
        #expect(text.contains("완성 프레임 12장, 바뀌지 않음(idle) 3번"))
    }

    @Test("준비 중 눌림을 알린다")
    func earlyKey() {
        var early = input
        early.readyMs = 200
        let text = RecordSummary.lines(early).joined(separator: "\n")
        #expect(text.contains("준비 중 눌림: up 95.0 ms"))
    }

    @Test("키 탭이 없으면 그렇게 알린다")
    func noTap() {
        var noTap = input
        noTap.tapPlacement = nil
        noTap.keys = []
        let text = RecordSummary.lines(noTap).joined(separator: "\n")
        #expect(text.contains("키 탭: 없음(입력 모니터링 권한"))
        #expect(text.contains("키 눌림: 없음"))
    }

    @Test("나타남 구간이 없으면 그렇게 알린다")
    func noSpans() {
        var empty = input
        empty.windowSamples = []
        let text = RecordSummary.lines(empty).joined(separator: "\n")
        #expect(text.contains("나타남 구간 0개"))
        #expect(text.contains("나타난 구간이 없다"))
    }
}

// MARK: - 파일 글

@Suite("record 파일")
struct RecordOutputTests {
    @Test("frames.csv 줄: 16칸, 상자 없으면 빈칸, 시각은 소수 첫째 자리")
    func framesCSV() {
        let withBox = RecordFrameRow(
            tMs: 8.333, index: 3,
            metrics: FrameMetrics(changed: 400, box: PixelBox(x: 20, y: 30, width: 40, height: 10), glass: 12.5, content: 3, stripe: 0.5),
            glassN: 0.25, contentN: 0.5, stripeN: 0.75, png: "0003.png"
        )
        #expect(RecordFrameRow.columns.count == 16)
        #expect(withBox.csv == "8.3,3,400,20,30,40,10,40.0,35.0,12.500,3.000,0.5000,0.2500,0.5000,0.7500,0003.png")
        let empty = RecordFrameRow(tMs: 0, index: 0, metrics: FrameMetrics(changed: 0, box: nil, glass: 0, content: 0, stripe: nil))
        #expect(empty.csv == "0.0,0,0,,,,,,,0.000,0.000,,,,,")
    }

    @Test("keys.csv와 windows.csv에는 머리줄이 있다")
    func headers() {
        #expect(RecordOutput.keysCSV([]) == "t_ms,key,state,repeat\n")
        let keys = RecordOutput.keysCSV([RecordKeyEvent(tMs: 1.26, event: BrightnessKeyEvent(key: .down, state: .up, isRepeat: false))])
        #expect(keys == "t_ms,key,state,repeat\n1.3,brightness-down,up,0\n")
        #expect(RecordOutput.windowsCSV([]).hasPrefix("t_ms,event,id,owner,pid,layer,x,y,w,h,alpha,onscreen\n"))
        #expect(RecordOutput.framesCSV([]).hasPrefix("t_ms,frame,changed,"))
    }

    @Test("파일 쓰기: 폴더 아래에만 쓰고, 이미 있는 폴더는 덮어쓰지 않는다")
    func write() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("osd-lab-record-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("record-001")
        let image = PixelImage(width: 4, height: 4, fill: (10, 20, 30, 255))!
        let result = RecordResult(
            rows: [RecordFrameRow(tMs: 0, index: 0, metrics: FrameMetrics(changed: 0, box: nil, glass: 0, content: 0, stripe: nil))],
            baseline: image, images: [3: image], windowRows: [], keyEvents: [], summaryLines: ["요약"], burstFPS: nil
        )
        try RecordOutput.write(result, to: folder)
        for name in ["windows.csv", "keys.csv", "frames.csv", "summary.txt", "baseline.png", "frames/0003.png"] {
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path), "없음: \(name)")
        }
        #expect(throws: (any Error).self) { try RecordOutput.write(result, to: folder) }
    }
}
