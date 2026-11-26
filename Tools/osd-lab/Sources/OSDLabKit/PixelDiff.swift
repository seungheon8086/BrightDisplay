import Foundation

/// 8비트 RGBA 그림(알파 곱한 premultiplied, 위에서 아래로, 행마다 빈틈 없음). 화면 없이 계산하려고 CGImage와 분리했다.
struct PixelImage: Equatable, Sendable {
    let width: Int
    let height: Int
    /// 길이 width × height × 4. 순서 R, G, B, A.
    let rgba: [UInt8]

    init?(width: Int, height: Int, rgba: [UInt8]) {
        guard width > 0, height > 0, rgba.count == width * height * 4 else { return nil }
        self.width = width
        self.height = height
        self.rgba = rgba
    }

    /// 한 가지 색으로 채운 그림.
    init?(width: Int, height: Int, fill: (r: UInt8, g: UInt8, b: UInt8, a: UInt8)) {
        guard width > 0, height > 0 else { return nil }
        self.init(width: width, height: height, rgba: (0..<width * height).flatMap { _ in [fill.r, fill.g, fill.b, fill.a] })
    }
}

/// 두 그림의 차이. 그림은 가운데를 맞춰 겹친다. 크기가 다르면 겹치지 않는 부분은 투명(0,0,0,0)과 비교한다.
struct PixelDiff: Equatable {
    /// 화소별 차이는 네 채널(R,G,B,A) 차이의 최댓값을 255로 나눈 값(0–1)이다.
    /// 평균 차이는 그 값의 합집합 캔버스 전체 평균이다.
    let meanDifference: Double
    /// 화소별 차이가 largeThreshold를 넘는 화소가 캔버스에서 차지하는 비율(0–1)
    let largeRatio: Double
    /// 큰 차이 화소를 감싸는 사각형(합집합 캔버스 화소 좌표). 큰 차이가 없으면 nil
    let largeBounds: PixelRect?
    /// 3 × 3 칸(왼쪽 위부터 가로 먼저)마다의 평균 차이
    let cellMeans: [Double]
    let canvasWidth: Int
    let canvasHeight: Int
    /// 차이를 색으로 그린 그림(캔버스 크기). 같으면 어두운 회색, 클수록 파랑 → 노랑 → 빨강.
    let image: PixelImage

    /// 큰 차이로 세는 기준: 화소 하나의 차이가 0.10(255 중 약 26)을 넘으면 큰 차이다. (Claude가 정함)
    static let largeThreshold = 0.10
    static let gridSize = 3

    struct PixelRect: Equatable {
        let x: Int, y: Int, width: Int, height: Int
    }

    static func compute(_ a: PixelImage, _ b: PixelImage) -> PixelDiff {
        let width = max(a.width, b.width)
        let height = max(a.height, b.height)
        // 가운데 맞춤: 작은 그림이 캔버스 가운데에 오게 한다. 홀수 차이는 왼쪽·위로 한 화소 덜 간다.
        let aOffset = ((width - a.width) / 2, (height - a.height) / 2)
        let bOffset = ((width - b.width) / 2, (height - b.height) / 2)

        func pixel(_ image: PixelImage, _ offset: (Int, Int), _ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8, UInt8) {
            let px = x - offset.0, py = y - offset.1
            guard px >= 0, py >= 0, px < image.width, py < image.height else { return (0, 0, 0, 0) }
            let index = (py * image.width + px) * 4
            return (image.rgba[index], image.rgba[index + 1], image.rgba[index + 2], image.rgba[index + 3])
        }

        var total = 0.0
        var largeCount = 0
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        var cellTotals = [Double](repeating: 0, count: gridSize * gridSize)
        var cellCounts = [Int](repeating: 0, count: gridSize * gridSize)
        var out = [UInt8](repeating: 0, count: width * height * 4)

        for y in 0..<height {
            let row = min(y * gridSize / height, gridSize - 1)
            for x in 0..<width {
                let p = pixel(a, aOffset, x, y), q = pixel(b, bOffset, x, y)
                let d = Double(max(abs(Int(p.0) - Int(q.0)), abs(Int(p.1) - Int(q.1)), abs(Int(p.2) - Int(q.2)), abs(Int(p.3) - Int(q.3)))) / 255
                total += d
                let cell = row * gridSize + min(x * gridSize / width, gridSize - 1)
                cellTotals[cell] += d
                cellCounts[cell] += 1
                if d > largeThreshold {
                    largeCount += 1
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
                let color = heat(d)
                let index = (y * width + x) * 4
                out[index] = color.0; out[index + 1] = color.1; out[index + 2] = color.2; out[index + 3] = 255
            }
        }

        let count = Double(width * height)
        return PixelDiff(
            meanDifference: total / count,
            largeRatio: Double(largeCount) / count,
            largeBounds: maxX >= 0 ? PixelRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1) : nil,
            cellMeans: zip(cellTotals, cellCounts).map { $1 == 0 ? 0 : $0 / Double($1) },
            canvasWidth: width, canvasHeight: height,
            image: PixelImage(width: width, height: height, rgba: out)!
        )
    }

    /// 차이 0은 어두운 회색, 0 초과는 파랑 → 노랑 → 빨강. 아주 작은 차이도 보이게 0.02에서 이미 파랑이 선명하다.
    static func heat(_ d: Double) -> (UInt8, UInt8, UInt8) {
        guard d > 0 else { return (32, 32, 32) }
        let t = min(max(d, 0), 1)
        func byte(_ x: Double) -> UInt8 { UInt8((min(max(x, 0), 1) * 255).rounded()) }
        if t < 0.5 {
            let u = t / 0.5  // 파랑 → 노랑
            return (byte(0.1 + 0.9 * u), byte(0.2 + 0.8 * u), byte(0.9 * (1 - u) + 0.1))
        }
        let u = (t - 0.5) / 0.5  // 노랑 → 빨강
        return (255, byte(1 - u), 0)
    }

    /// 칸 이름 (3 × 3): 가로 왼쪽·가운데·오른쪽, 세로 위·가운데·아래
    static func cellName(_ index: Int) -> String {
        let columns = ["왼쪽", "가운데", "오른쪽"], rows = ["위", "가운데", "아래"]
        let r = rows[index / gridSize], c = columns[index % gridSize]
        return r == "가운데" && c == "가운데" ? "한가운데" : "\(r) \(c)"
    }

    /// 차이가 가장 큰 칸 최대 n개(평균 차이가 0보다 큰 것만), 큰 쪽부터.
    func worstCells(_ n: Int = 3) -> [(name: String, mean: Double)] {
        cellMeans.enumerated()
            .filter { $0.element > 0 }
            .sorted { $0.element > $1.element }
            .prefix(n)
            .map { (PixelDiff.cellName($0.offset), $0.element) }
    }

    /// 사람이 읽는 한 줄.
    var summary: String {
        let bounds = largeBounds.map { "큰 차이 영역 x=\($0.x) y=\($0.y) \($0.width)×\($0.height)px" } ?? "큰 차이 없음"
        let worst = worstCells().map { "\($0.name) \(String(format: "%.3f", $0.mean))" }.joined(separator: ", ")
        return String(format: "평균 차이 %.4f, 큰 차이(>%.2f) %.2f%%, ", meanDifference, PixelDiff.largeThreshold, largeRatio * 100)
            + "캔버스 \(canvasWidth)×\(canvasHeight)px, \(bounds), 차이 큰 칸: \(worst.isEmpty ? "없음" : worst)"
    }
}
