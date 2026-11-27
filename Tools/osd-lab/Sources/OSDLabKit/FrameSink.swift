import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

extension ImageConversion {
    /// 32비트 BGRA 화소 버퍼를 RGBA `PixelImage`로. 행 끝 빈칸(bytesPerRow)은 건너뛴다. 다른 형식이면 nil.
    static func pixelImage(fromBGRA buffer: CVPixelBuffer) -> PixelImage? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 0, height > 0, stride >= width * 4 else { return nil }
        let source = base.assumingMemoryBound(to: UInt8.self)
        let rgba = [UInt8](unsafeUninitializedCapacity: width * height * 4) { out, count in
            for y in 0..<height {
                let row = source + y * stride
                for x in 0..<width {
                    let s = x * 4, d = (y * width + x) * 4
                    out[d] = row[s + 2]
                    out[d + 1] = row[s + 1]
                    out[d + 2] = row[s]
                    out[d + 3] = row[s + 3]
                }
            }
            count = width * height * 4
        }
        return PixelImage(width: width, height: height, rgba: rgba)
    }
}

/// ScreenCaptureKit 스트림이 보내는 프레임을 받아 바로 숫자를 계산하는 쪽. 스트림 전용 큐에서 불린다.
/// 첫 완성 프레임이 기준 배경이다. 그림은 앞 프레임과 달라진 것만 메모리에 두고(최대 `RecordLimits.maxPNG`장), PNG는 스트림을 멈춘 뒤에 쓴다.
final class FrameSink: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Captured: Sendable {
        var rows: [RecordFrameRow] = []
        var baseline: PixelImage?
        /// 달라진 프레임 그림: 프레임 번호 → 그림
        var images: [Int: PixelImage] = [:]
        /// `.idle`("바뀌지 않음") 프레임 수
        var idle = 0
        /// 크기가 기준과 달라 버린 프레임 수
        var mismatched = 0
        var pngLimitReached = false
        var error: String?
    }

    let queue = DispatchQueue(label: "osd-lab.record.frames", qos: .userInteractive)
    private let lock = NSLock()
    private let startNs: UInt64
    private let masks: RecordMasks
    private let stripes: Bool
    private var analyzer: FrameAnalyzer?
    private var previous: PixelImage?
    private var captured = Captured()

    init(startNs: UInt64, masks: RecordMasks, stripes: Bool) {
        self.startNs = startNs
        self.masks = masks
        self.stripes = stripes
    }

    var hasBaseline: Bool { lock.withLock { captured.baseline != nil } }
    var error: String? { lock.withLock { captured.error } }
    var snapshot: Captured { lock.withLock { captured } }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first,
              let rawStatus = info[.status] as? Int, let status = SCFrameStatus(rawValue: rawStatus)
        else { return }
        guard status == .complete else {
            if status == .idle { lock.withLock { captured.idle += 1 } }
            return
        }
        guard let ticks = info[.displayTime] as? UInt64,
              let buffer = sampleBuffer.imageBuffer, let image = ImageConversion.pixelImage(fromBGRA: buffer)
        else { return }
        process(image, ns: MachClock.nanoseconds(fromTicks: ticks))
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        lock.withLock { captured.error = "스트림이 멈췄다: \(error.localizedDescription)" }
    }

    // MARK: 프레임 처리

    private func process(_ image: PixelImage, ns: UInt64) {
        lock.withLock {
            let tMs = MachClock.milliseconds(ns, since: startNs)
            guard let analyzer else {
                // 첫 완성 프레임 = 기준 배경. 프레임 0으로 올린다(Δ 0, 줄무늬 비율 1).
                let created = FrameAnalyzer(baseline: image, masks: masks, stripes: stripes)
                self.analyzer = created
                previous = image
                captured.baseline = image
                if let metrics = created.metrics(of: image) {
                    captured.rows.append(RecordFrameRow(tMs: tMs, index: 0, metrics: metrics))
                }
                return
            }
            guard let metrics = analyzer.metrics(of: image) else {
                captured.mismatched += 1
                return
            }
            let index = captured.rows.count
            var row = RecordFrameRow(tMs: tMs, index: index, metrics: metrics)
            if image != previous {
                if captured.images.count < RecordLimits.maxPNG {
                    captured.images[index] = image
                    row.png = String(format: "%04d.png", index)
                } else {
                    captured.pngLimitReached = true
                }
            }
            previous = image
            captured.rows.append(row)
        }
    }
}
