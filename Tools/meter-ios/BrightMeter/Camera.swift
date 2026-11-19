import AVFoundation
import MeterCore

struct Capabilities {
    let report: [String: Any]
    let nRange: ClosedRange<Int>?
    let minISO: Float
    let problem: String?
}

actor Camera {
    nonisolated let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var retainedDelegate: PhotoDelegate?
    private var pressureObservation: NSKeyValueObservation?
    private var lockedGains: AVCaptureDevice.WhiteBalanceGains?
    private var pendingSetting: (id: UUID, continuation: CheckedContinuation<Void, Error>)?

    func prepare(onPressure: @escaping (String?) -> Void) throws {
        if device == nil {
            guard let rear = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                throw MeterError("후면 광각 카메라를 찾을 수 없습니다.")
            }
            let input = try AVCaptureDeviceInput(device: rear)
            session.beginConfiguration()
            session.sessionPreset = .photo
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                throw MeterError("카메라 입력을 연결할 수 없습니다.")
            }
            session.addInput(input)
            guard session.canAddOutput(output) else {
                session.removeInput(input)
                session.commitConfiguration()
                throw MeterError("사진 출력을 연결할 수 없습니다.")
            }
            session.addOutput(output)
            if output.isAppleProRAWEnabled { output.isAppleProRAWEnabled = false }
            if output.isResponsiveCaptureEnabled { output.isResponsiveCaptureEnabled = false }
            if output.isZeroShutterLagEnabled { output.isZeroShutterLagEnabled = false }
            output.maxPhotoQualityPrioritization = .speed
            session.commitConfiguration()
            device = rear
            pressureObservation = rear.observe(\.systemPressureState, options: [.initial, .new]) { device, _ in
                onPressure(pressureName(device.systemPressureState.level))
            }
        }
        if !session.isRunning { session.startRunning() }
        guard session.isRunning else { throw MeterError("카메라 세션을 시작할 수 없습니다.") }
    }

    private var rawTypes: [OSType] { output.availableRawPhotoPixelFormatTypes }
    private var bayerTypes: [OSType] { rawTypes.filter(AVCapturePhotoOutput.isBayerRAWPixelFormat) }

    private func formatReport(_ format: AVCaptureDevice.Format) -> [String: Any] {
        let dim = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let minimum = format.minExposureDuration.seconds
        let maximum = format.maxExposureDuration.seconds
        return ["width": dim.width, "height": dim.height,
                "media_subtype": fourCC(CMFormatDescriptionGetMediaSubType(format.formatDescription)),
                "photo_dimensions": format.supportedMaxPhotoDimensions.map { ["width": $0.width, "height": $0.height] },
                "min_iso": format.minISO, "max_iso": format.maxISO,
                "min_exposure_s": minimum.isFinite ? minimum as Any : NSNull(),
                "max_exposure_s": maximum.isFinite ? maximum as Any : NSNull(),
                "global_tone_mapping_supported": format.isGlobalToneMappingSupported,
                "video_hdr_supported": format.isVideoHDRSupported]
    }

    func capabilities() throws -> Capabilities {
        guard let device else { throw MeterError("카메라가 준비되지 않았습니다.") }
        let active = device.activeFormat
        let raw = rawTypes.map(fourCC)
        let bayer = bayerTypes.map(fourCC)
        let formats = device.formats
        var items = formats.map(formatReport)
        // .photo에서 Bayer가 없을 때만 다른 형식의 출력을 조사하고 프리셋을 복원한다. (#17)
        if bayer.isEmpty {
            defer {
                session.beginConfiguration()
                session.sessionPreset = .photo
                session.commitConfiguration()
            }
            for (index, format) in formats.enumerated() {
                session.beginConfiguration()
                do {
                    try device.lockForConfiguration()
                    device.activeFormat = format
                    device.unlockForConfiguration()
                } catch {
                    session.commitConfiguration()
                    items[index]["probe_error"] = error.localizedDescription
                    continue
                }
                session.commitConfiguration()
                items[index]["bayer_pixel_formats"] = bayerTypes.map(fourCC)
            }
        }
        let nRange = Exposure.range(minimum: active.minExposureDuration.seconds, maximum: active.maxExposureDuration.seconds)
        let focus = device.isFocusModeSupported(.locked) && device.isLockingFocusWithCustomLensPositionSupported
        let wb = device.isWhiteBalanceModeSupported(.locked)
        let gains = device.isLockingWhiteBalanceWithCustomDeviceGainsSupported
        let exposure = device.isExposureModeSupported(.custom)
        let controls = ["custom_exposure": exposure, "locked_white_balance": wb, "custom_wb_gains": gains,
                        "locked_lens_position": focus]
        let problem: String?
        if bayer.isEmpty { problem = ".photo 형식에서 Bayer RAW를 사용할 수 없습니다." }
        else if !focus || !wb || !gains || !exposure { problem = "필수 고정 설정을 지원하지 않습니다. controls 항목을 확인하세요." }
        else if nRange == nil { problem = "기기 범위에 n/120초가 없습니다." }
        else { problem = nil }
        let report: [String: Any] = ["active_format": formatReport(active), "formats": items, "controls": controls,
                                     "raw_pixel_formats": raw, "bayer_pixel_formats": bayer]
        return Capabilities(report: report, nRange: nRange, minISO: active.minISO, problem: problem)
    }

    private func applySetting(_ device: AVCaptureDevice,
                              _ setter: (@escaping @Sendable (CMTime) -> Void) -> Void) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                do {
                    try device.lockForConfiguration()
                    defer { device.unlockForConfiguration() }
                    pendingSetting = (id, continuation)
                    setter { _ in Task { await self.finishSetting(id, result: .success(())) } }
                } catch { continuation.resume(throwing: error) }
            }
        } onCancel: {
            Task { await self.finishSetting(id, result: .failure(CancellationError())) }
        }
    }

    // 중단된 설정의 늦은 완료 통지가 다음 설정을 완료시키지 않게 한다. (#17)
    private func finishSetting(_ id: UUID, result: Result<Void, Error>) {
        guard let pendingSetting, pendingSetting.id == id else { return }
        self.pendingSetting = nil
        pendingSetting.continuation.resume(with: result)
    }

    func apply(n: Int, lens: Float, newSession: Bool) async throws -> (requestedISO: Float, actual: Readback) {
        guard let device, session.isRunning, !session.isInterrupted else { throw MeterError("카메라 세션이 중단되었습니다.") }
        let format = device.activeFormat
        guard let range = Exposure.range(minimum: format.minExposureDuration.seconds, maximum: format.maxExposureDuration.seconds),
              range.contains(n), device.isFocusModeSupported(.locked), device.isLockingFocusWithCustomLensPositionSupported,
              device.isWhiteBalanceModeSupported(.locked), device.isLockingWhiteBalanceWithCustomDeviceGainsSupported,
              device.isExposureModeSupported(.custom) else { throw MeterError("기기가 요청한 고정 설정을 지원하지 않습니다.") }
        try applyDeviceOptions(device)
        if newSession || lockedGains == nil {
            var gains = device.deviceWhiteBalanceGains
            let maxGain = device.maxWhiteBalanceGain
            gains.redGain = min(max(1, gains.redGain), maxGain)
            gains.greenGain = min(max(1, gains.greenGain), maxGain)
            gains.blueGain = min(max(1, gains.blueGain), maxGain)
            lockedGains = gains
        }
        guard let lockedGains else { throw MeterError("WB 이득을 읽을 수 없습니다.") }
        try await applySetting(device) { device.setFocusModeLocked(lensPosition: lens, completionHandler: $0) }
        try await applySetting(device) { device.setWhiteBalanceModeLocked(with: lockedGains, completionHandler: $0) }
        try await applySetting(device) {
            device.setExposureModeCustom(duration: CMTime(value: Int64(n), timescale: 120),
                                         iso: format.minISO, completionHandler: $0)
        }
        return (format.minISO, Readback(device))
    }

    private func applyDeviceOptions(_ device: AVCaptureDevice) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.activeFormat.isVideoHDRSupported {
            device.automaticallyAdjustsVideoHDREnabled = false
            device.isVideoHDREnabled = false
        }
        if device.isLowLightBoostSupported { device.automaticallyEnablesLowLightBoostWhenAvailable = false }
        device.isSubjectAreaChangeMonitoringEnabled = false
        device.videoZoomFactor = 1
    }

    func photo(roi: Int?) async throws -> Shot {
        try Task.checkCancellation()
        guard let device, session.isRunning, !session.isInterrupted, retainedDelegate == nil,
              let type = bayerTypes.first(where: { CFA(fourCC: fourCC($0)) != nil }) ?? bayerTypes.first else {
            throw MeterError("bayer_capture_unavailable")
        }
        let settings = AVCapturePhotoSettings(rawPixelFormatType: type)
        settings.photoQualityPrioritization = .speed
        settings.flashMode = .off
        defer { retainedDelegate = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = PhotoDelegate(device: device, roiSize: roi) { continuation.resume(with: $0) }
            retainedDelegate = delegate
            delegate.requested = Date()
            output.capturePhoto(with: settings, delegate: delegate)
        }
    }
}

func pressureName(_ level: AVCaptureDevice.SystemPressureState.Level) -> String? {
    switch level {
    case .nominal: "nominal"
    case .fair: "fair"
    case .serious: "serious"
    case .critical: "critical"
    case .shutdown: "shutdown"
    default: nil
    }
}
