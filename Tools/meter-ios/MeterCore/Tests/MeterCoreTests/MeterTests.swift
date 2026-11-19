import Foundation
import Testing
@testable import MeterCore

private func stats(_ values: [UInt16], width: Int = 4, height: Int = 4, stride: Int = 4,
                   size: Int = 4, cfa: CFA = .RGGB, white: Double? = nil, bits: Int? = 14) throws -> ROIStats {
    try values.withUnsafeBufferPointer {
        try measure($0, width: width, height: height, stride: stride, size: size,
                    cfa: cfa, whiteLevel: white, bitDepth: bits)
    }
}

@Test(arguments: ["rgg4", "grb4", "gbr4", "bgg4"])
func cfaAndChannelStatistics(fourCC: String) throws {
    let expected: [String: ([Channel], String)] = [
        "rgg4": ([.r, .g1, .g2, .b], "RGGB"), "grb4": ([.g1, .r, .b, .g2], "GRBG"),
        "gbr4": ([.g2, .b, .r, .g1], "GBRG"), "bgg4": ([.b, .g2, .g1, .r], "BGGR")
    ]
    let cfa = try #require(CFA(fourCC: fourCC))
    let (order, name) = try #require(expected[fourCC])
    #expect(cfa.rawValue == name)
    let values: [UInt16] = [10, 20, 14, 24, 999, 30, 40, 34, 44, 999,
                            10, 20, 14, 24, 999, 30, 40, 34, 44, 999]
    let result = try stats(values, stride: 5, cfa: cfa)
    for (i, channel) in order.enumerated() {
        let data = try #require(result.channels[channel])
        let base = (i + 1) * 10
        #expect(data.n == 4)
        #expect(data.mean == Double(base + 2))
        #expect(data.std == 2)
        #expect(data.min == UInt16(base))
        #expect(data.max == UInt16(base + 4))
        #expect(data.sat == 0)
    }
}

@Test func fullSizeSum() throws {
    let values = [UInt16](repeating: 16383, count: 1024 * 1024)
    let result = try stats(values, width: 1024, height: 1024, stride: 1024, size: 1024)
    for channel in Channel.allCases {
        let data = try #require(result.channels[channel])
        #expect(data.mean == 16383 && data.n == 262144 && data.std == 0 && data.sat == data.n)
    }
}

@Test func saturation() throws {
    let values: [UInt16] = [99, 0, 100, 0, 0, 0, 0, 0, 101, 0, 16383, 0, 0, 0, 0, 0]
    #expect(try stats(values, white: 100).channels[.r]?.sat == 3)
    #expect(try stats(values).channels[.r]?.sat == 1)
    #expect(try stats(values, bits: nil).channels[.r]?.sat == nil)
}

@Test func center() throws {
    let even = try ROI(width: 4032, height: 3024, size: 512)
    #expect(even.x == 1760 && even.y == 1256)
    let odd = try ROI(width: 1031, height: 1037, size: 1024)
    #expect(odd.x == 2 && odd.y == 6)
    #expect(throws: BayerError.roiOutOfBounds) { try ROI(width: 512, height: 255, size: 256) }
}

@Test func greenRowPairs() throws {
    let rowPair: [UInt16] = [0, 10, 0, 10, 30, 0, 30, 0]
    #expect(try stats([UInt16](repeating: 10, count: 16)).greenRowMeanStd == 0)
    #expect(try stats(rowPair + rowPair).greenRowMeanStd == 0)
    #expect(try stats(rowPair + rowPair.map { $0 + 8 }).greenRowMeanStd == 4)
}

@Test func csvContract() throws {
    let expected = """
    capture_id,burst_id,shot_in_burst,mode,requested_at,will_capture_at,delivered_at,iso_requested,iso_actual,exposure_s_requested,exposure_s_actual,lens_position,wb_gain_r,wb_gain_g,wb_gain_b,filter,raw_pixel_format,raw_width,raw_height,cfa_pattern,black_r,black_g1,black_g2,black_b,white_level,roi_x,roi_y,roi_w,roi_h,n_r,mean_r,std_r,min_r,max_r,sat_r,n_g1,mean_g1,std_g1,min_g1,max_g1,sat_g1,n_g2,mean_g2,std_g2,min_g2,max_g2,sat_g2,n_b,mean_b,std_b,min_b,max_b,sat_b,g_rowmean_std,thermal_state,system_pressure,dng_file,note
    """
    #expect(csvLine(CaptureCSV.columns) == expected)
    let value = 1.0 / 120
    let line = CaptureCSV.line(["exposure_s_actual": String(value), "capture_id": "1", "note": "ok"])
    let fields = line.components(separatedBy: ",")
    #expect(fields.count == CaptureCSV.columns.count && fields[0] == "1" && fields[1].isEmpty)
    #expect(Double(fields[10]) == value && fields.last == "ok")
    #expect(csvLine(["", "a,b", "say\"hi", "a\r\nb"]) == ",\"a,b\",\"say\"\"hi\",\"a\r\nb\"")
}

@Test func timestampsAndSessionNames() throws {
    let clock = MeterClock(timeZone: try #require(TimeZone(secondsFromGMT: 9 * 3600)))
    let date = Date(timeIntervalSince1970: 0.345)
    #expect(clock.string(date) == "1970-01-01T09:00:00.345+09:00")
    let base = clock.sessionName(date)
    #expect(base == "m1-19700101-0900")
    #expect(availableSessionName(base) { _ in false } == base)
    #expect(availableSessionName(base) { $0 == base } == base + "-2")
    #expect(availableSessionName(base) { [base, base + "-2"].contains($0) } == base + "-3")
}

@Test func exposureRules() {
    #expect(Exposure.seconds(n: 4) == 1.0 / 30)
    #expect(Exposure.range(minimum: 0.01, maximum: 0.035) == 2...4)
    #expect(Exposure.range(minimum: 0.001, maximum: 1.0 / 120) == 1...1)
    #expect(Exposure.range(minimum: 0.001, maximum: 0.005) == nil)
    #expect(!Exposure.mismatches(actual: 1.01, requested: 1))
    #expect(!Exposure.mismatches(actual: 0.99, requested: 1))
    #expect(Exposure.mismatches(actual: 1.010001, requested: 1))
    #expect(Exposure.mismatches(actual: 0.989999, requested: 1))
}
