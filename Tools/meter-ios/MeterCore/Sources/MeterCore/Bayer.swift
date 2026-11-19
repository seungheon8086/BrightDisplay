import Foundation

public enum Channel: Int, CaseIterable, Sendable {
    case r, g1, g2, b
}

public enum CFA: String, CaseIterable, Sendable {
    case RGGB, GRBG, GBRG, BGGR

    public init?(fourCC: String) {
        switch fourCC {
        case "rgg4": self = .RGGB
        case "grb4": self = .GRBG
        case "gbr4": self = .GBRG
        case "bgg4": self = .BGGR
        default: return nil
        }
    }

    // G1은 R과 같은 줄, G2는 B와 같은 줄이다. (#17)
    public var tile: [Channel] {
        switch self {
        case .RGGB: [.r, .g1, .g2, .b]
        case .GRBG: [.g1, .r, .b, .g2]
        case .GBRG: [.g2, .b, .r, .g1]
        case .BGGR: [.b, .g2, .g1, .r]
        }
    }

    public func blackLevels(_ values: [Double]) -> [Channel: Double] {
        if values.count == 1 { return Dictionary(uniqueKeysWithValues: tile.map { ($0, values[0]) }) }
        guard values.count == 4 else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(tile, values))
    }
}

public struct ROI: Equatable, Sendable {
    public let x: Int
    public let y: Int
    public let size: Int

    public init(width: Int, height: Int, size: Int) throws {
        guard size > 0, size.isMultiple(of: 2), width >= size, height >= size else {
            throw BayerError.roiOutOfBounds
        }
        x = ((width - size) / 2) & ~1
        y = ((height - size) / 2) & ~1
        self.size = size
    }
}

public enum BayerError: String, Error {
    case roiOutOfBounds = "roi_out_of_bounds"
    case invalidBuffer = "invalid_raw_buffer"
}

public struct ChannelStats: Sendable {
    public let n: Int
    public let mean: Double
    public let std: Double
    public let min: UInt16
    public let max: UInt16
    public let sat: Int?
}

public struct ROIStats: Sendable {
    public let roi: ROI
    public let channels: [Channel: ChannelStats]
    public let greenRowMeanStd: Double
}

public func measure(_ pixels: UnsafeBufferPointer<UInt16>, width: Int, height: Int, stride: Int,
                    size: Int, cfa: CFA, whiteLevel: Double?, bitDepth: Int?) throws -> ROIStats {
    let roi = try ROI(width: width, height: height, size: size)
    guard stride >= width, pixels.count >= width, height - 1 <= (pixels.count - width) / stride else {
        throw BayerError.invalidBuffer
    }
    let threshold = whiteLevel ?? bitDepth.flatMap { (1...16).contains($0) ? Double((1 << $0) - 1) : nil }
    let tile = cfa.tile
    var sums = [Int64](repeating: 0, count: 4)
    var minimum = [UInt16](repeating: .max, count: 4)
    var maximum = [UInt16](repeating: 0, count: 4)
    var saturated = [Int](repeating: 0, count: 4)
    var greenRows: [Double] = []
    var greenSum: Int64 = 0

    for y in 0..<size {
        let start = (roi.y + y) * stride + roi.x
        for x in 0..<size {
            let i = ((y & 1) << 1) + (x & 1)
            let value = pixels[start + x]
            sums[i] += Int64(value)
            minimum[i] = min(minimum[i], value)
            maximum[i] = max(maximum[i], value)
            if let threshold, Double(value) >= threshold { saturated[i] += 1 }
            if tile[i] == .g1 || tile[i] == .g2 { greenSum += Int64(value) }
        }
        if y & 1 == 1 {
            greenRows.append(Double(greenSum) / Double(size))
            greenSum = 0
        }
    }

    let count = (size / 2) * (size / 2)
    let means = sums.map { Double($0) / Double(count) }
    var squared = [Double](repeating: 0, count: 4)
    for y in 0..<size {
        let start = (roi.y + y) * stride + roi.x
        for x in 0..<size {
            let i = ((y & 1) << 1) + (x & 1)
            let delta = Double(pixels[start + x]) - means[i]
            squared[i] += delta * delta
        }
    }
    var channels: [Channel: ChannelStats] = [:]
    for (i, channel) in tile.enumerated() {
        channels[channel] = ChannelStats(n: count, mean: means[i], std: sqrt(squared[i] / Double(count)),
                                         min: minimum[i], max: maximum[i], sat: threshold == nil ? nil : saturated[i])
    }
    let greenMean = greenRows.reduce(0, +) / Double(greenRows.count)
    let greenSquared = greenRows.reduce(0) { $0 + ($1 - greenMean) * ($1 - greenMean) }
    return ROIStats(roi: roi, channels: channels, greenRowMeanStd: sqrt(greenSquared / Double(greenRows.count)))
}
