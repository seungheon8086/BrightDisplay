import AVFoundation
import ImageIO
import MeterCore

func fourCC(_ code: OSType) -> String {
    String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, encoding: .isoLatin1) ?? ""
}

struct RawInfo {
    let width: Int
    let height: Int
    let format: String
    let cfa: CFA?
    let cfaSource: String?
    let black: [Double]
    let blackSource: String?
    let white: Double?
    let whiteSource: String?

    init(buffer: CVPixelBuffer, metadata: [String: Any], data: Data?) {
        width = CVPixelBufferGetWidth(buffer)
        height = CVPixelBufferGetHeight(buffer)
        format = fourCC(CVPixelBufferGetPixelFormatType(buffer))
        let photoDNG = metadata[kCGImagePropertyDNGDictionary as String] as? [String: Any] ?? [:]
        let known = CFA(fourCC: format)
        var sources = [("photo.metadata", metadata)]
        if (photoDNG["BlackLevel"] == nil || photoDNG["WhiteLevel"] == nil || known == nil),
           let data, let image = CGImageSourceCreateWithData(data as CFData, nil) {
            // DNG의 미리보기와 RAW가 서로 다른 이미지 항목일 수 있다. (#17)
            for index in 0..<CGImageSourceGetCount(image) {
                if let properties = CGImageSourceCopyPropertiesAtIndex(image, index, nil) as? [String: Any] {
                    sources.append(("imageio[\(index)]", properties))
                }
            }
        }
        func level(_ key: String) -> ([Double], String?) {
            for (source, properties) in sources {
                let dng = properties[kCGImagePropertyDNGDictionary as String] as? [String: Any]
                guard let value = dng?[key] else { continue }
                let numbers = value as? [NSNumber] ?? (value as? NSNumber).map { [$0] } ?? []
                let values = numbers.map(\.doubleValue)
                if !values.isEmpty && values.allSatisfy(\.isFinite) { return (values, "\(source).{DNG}.\(key)") }
            }
            return ([], nil)
        }
        (black, blackSource) = level(kCGImagePropertyDNGBlackLevel as String)
        let (whites, origin) = level(kCGImagePropertyDNGWhiteLevel as String)
        white = whites.first
        whiteSource = origin
        if let known {
            cfa = known
            cfaSource = "raw_pixel_format"
        } else {
            var found: (CFA, String)?
            for (source, properties) in sources {
                for group in [kCGImagePropertyDNGDictionary, kCGImagePropertyExifDictionary] {
                    let dict = properties[group as String] as? [String: Any]
                    if let value = dict?["CFAPattern"], let pattern = Self.pattern(value) {
                        found = (pattern, "\(source).\(group).CFAPattern")
                        break
                    }
                }
                if found != nil { break }
            }
            if found == nil,
               let value = CVBufferCopyAttachment(buffer, kCVPixelBufferVersatileBayerKey_BayerPattern, nil) as? NSNumber,
               let pattern = [0: CFA.RGGB, 1: .GRBG, 2: .GBRG, 3: .BGGR][value.intValue] {
                found = (pattern, "pixel_buffer.bayer_pattern")
            }
            cfa = found?.0
            cfaSource = found?.1
        }
    }

    private static func pattern(_ value: Any) -> CFA? {
        if let text = value as? String { return CFA(rawValue: text.uppercased()) }
        let codes: [Int]
        if let data = value as? Data { codes = data.map(Int.init) }
        else { codes = (value as? [NSNumber] ?? []).map(\.intValue) }
        let colors: ArraySlice<Int>
        if codes.count == 4 { colors = codes[...] }
        else if codes.count == 8, [[2,0,2,0], [0,2,0,2]].contains(Array(codes.prefix(4))) {
            colors = codes.suffix(4)
        } else { return nil }
        return CFA(rawValue: colors.map { [0: "R", 1: "G", 2: "B"][$0] ?? "?" }.joined())
    }

    func statistics(buffer: CVPixelBuffer, size: Int) throws -> ROIStats {
        guard let cfa else { throw MeterError("cfa_unknown") }
        // 레이아웃을 아는 형식에서만 UInt16 줄 간격을 적용한다. (#17)
        guard CFA(fourCC: format) != nil || format == "bp16" else { throw MeterError("unsupported_raw_layout") }
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else {
            throw MeterError("raw_buffer_lock_failed")
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let bytes = CVPixelBufferGetBytesPerRow(buffer)
        guard bytes.isMultiple(of: 2), !CVPixelBufferIsPlanar(buffer),
              let address = CVPixelBufferGetBaseAddress(buffer) else { throw MeterError("invalid_raw_buffer") }
        let words = UnsafeBufferPointer(start: address.assumingMemoryBound(to: UInt16.self), count: bytes / 2 * height)
        return try measure(words, width: width, height: height, stride: bytes / 2, size: size, cfa: cfa,
                           whiteLevel: white, bitDepth: CFA(fourCC: format) == nil ? nil : 14)
    }

    var report: [String: Any] {
        ["raw_width": width, "raw_height": height, "raw_pixel_format": format,
         "cfa_pattern": cfa?.rawValue as Any, "cfa_source": cfaSource as Any,
         "black_level": black.isEmpty ? NSNull() as Any : black, "black_level_source": blackSource as Any,
         "white_level": white as Any, "white_level_source": whiteSource as Any]
    }
}

struct Readback {
    let iso: Float
    let exposure: Double
    let lens: Float
    let gains: AVCaptureDevice.WhiteBalanceGains

    init(_ device: AVCaptureDevice) {
        iso = device.iso
        exposure = device.exposureDuration.seconds
        lens = device.lensPosition
        gains = device.deviceWhiteBalanceGains
    }

    var fields: [String: String] {
        func number<T: BinaryFloatingPoint & LosslessStringConvertible>(_ value: T) -> String? {
            value.isFinite ? String(value) : nil
        }
        return ["iso_actual": number(iso), "exposure_s_actual": number(exposure), "lens_position": number(lens),
                "wb_gain_r": number(gains.redGain), "wb_gain_g": number(gains.greenGain),
                "wb_gain_b": number(gains.blueGain)].compactMapValues { $0 }
    }
}

struct Shot {
    let info: RawInfo
    let data: Data?
    let stats: ROIStats?
    let actual: Readback
    let requested: Date
    let willCapture: Date
    let delivered: Date
    let thermal: String?
    let pressure: String?
}

final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    let device: AVCaptureDevice
    let roiSize: Int?
    let finish: (Result<Shot, Error>) -> Void
    var requested = Date()
    private var actual: Readback?
    private var willCapture: Date?
    private var result: Result<Shot, Error>?

    init(device: AVCaptureDevice, roiSize: Int?, finish: @escaping (Result<Shot, Error>) -> Void) {
        self.device = device
        self.roiSize = roiSize
        self.finish = finish
    }

    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor settings: AVCaptureResolvedPhotoSettings) {
        willCapture = Date()
        actual = Readback(device)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let delivered = Date()
        result = Result {
            if let error { throw error }
            guard photo.isRawPhoto, let buffer = photo.pixelBuffer else { throw MeterError("raw_buffer_missing") }
            guard let actual, let willCapture else { throw MeterError("will_capture_missing") }
            let thermal = thermalName(ProcessInfo.processInfo.thermalState)
            let pressure = pressureName(device.systemPressureState.level)
            let data = photo.fileDataRepresentation()
            let info = RawInfo(buffer: buffer, metadata: photo.metadata, data: data)
            let stats = try roiSize.map { try info.statistics(buffer: buffer, size: $0) }
            return Shot(info: info, data: data, stats: stats, actual: actual, requested: requested,
                        willCapture: willCapture, delivered: delivered, thermal: thermal, pressure: pressure)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if let error { finish(.failure(error)) }
        else { finish(result ?? .failure(MeterError("photo_missing"))) }
    }
}

func thermalName(_ state: ProcessInfo.ThermalState) -> String? {
    switch state {
    case .nominal: "nominal"
    case .fair: "fair"
    case .serious: "serious"
    case .critical: "critical"
    @unknown default: nil
    }
}
