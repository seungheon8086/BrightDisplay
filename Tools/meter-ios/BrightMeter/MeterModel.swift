import AVFoundation
import MeterCore
import SwiftUI

@MainActor
final class MeterModel: ObservableObject {
    let camera = Camera()
    @Published var sessionName = MeterClock().sessionName(Date())
    @Published var roiSize = 512
    @Published var filter = "none"
    @Published var burstCount = "3"
    @Published var n = 1
    @Published var lens: Float = 0
    @Published var delay = 0
    @Published private(set) var nRange: ClosedRange<Int>?
    @Published private(set) var minISO: Float?
    @Published private(set) var readback: Readback?
    @Published private(set) var report = ""
    @Published private(set) var cameraReady = false
    @Published private(set) var rawSize: CGSize?
    @Published private(set) var busy = false
    @Published private(set) var interrupted = false
    @Published private(set) var configured = false
    @Published private(set) var session: SessionFiles?
    @Published private(set) var lastFolder: URL?
    @Published private(set) var thermal = thermalName(ProcessInfo.processInfo.thermalState)
    @Published private(set) var pressure: String?
    @Published private(set) var lastShot = ""
    @Published private(set) var lastWarnings: [String] = []
    @Published var message = ""
    @Published var shareItem: ShareItem?

    private var reportData = Data()
    private var appliedN: Int?
    private var appliedLens: Float?
    private var nextID = 1
    private var burstID = 0
    private var storageBlocked = false
    private var foreground = true
    private var recoveryPending = false
    private var started = false
    private var operation: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init() {
        observe(AVCaptureSession.wasInterruptedNotification, object: camera.session) { model, note in
            let code = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber
            model.interrupt(reason: code.map { "avfoundation_\($0)" } ?? "avfoundation")
        }
        observe(AVCaptureSession.interruptionEndedNotification, object: camera.session) { model, _ in model.recoverIfReady() }
        observe(AVCaptureSession.runtimeErrorNotification, object: camera.session) { model, note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
            model.interrupt(reason: error?.localizedDescription ?? "runtime_error")
            model.recoverIfReady()
        }
        observe(ProcessInfo.thermalStateDidChangeNotification, object: nil) { model, _ in
            model.thermal = thermalName(ProcessInfo.processInfo.thermalState)
            model.event("thermal_changed", [("thermal_state", model.thermal ?? "")])
        }
    }

    private func observe(_ name: Notification.Name, object: AnyObject?,
                         action: @escaping @MainActor (MeterModel, Notification) -> Void) {
        let token = NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                if let self { action(self, note) }
            }
        }
        observers.append(token)
    }

    var canShoot: Bool {
        cameraReady && session != nil && !busy && !interrupted && configured && !storageBlocked &&
        appliedN == n && appliedLens == lens && (Int(burstCount) ?? 0) > 0
    }

    var readbackDiffers: Bool {
        guard let readback, let minISO, let appliedN else { return false }
        return Exposure.mismatches(actual: Double(readback.iso), requested: Double(minISO)) ||
            Exposure.mismatches(actual: readback.exposure, requested: Exposure.seconds(n: appliedN))
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        operation = Task {
            do { try await action() }
            catch is CancellationError { }
            catch { message = Self.reason(error) }
            operation = nil
            busy = false
            if recoveryPending { recoverIfReady() }
        }
    }

    private static func reason(_ error: Error) -> String {
        (error as? BayerError)?.rawValue ?? error.localizedDescription
    }

    private func event(_ name: String, _ fields: [(String, String)] = []) {
        do { try session?.event(name, fields) }
        catch { message = "events.csv 기록 실패 · \(error.localizedDescription)" }
    }

    func launch() {
        guard !started else { return }
        started = true
        refresh()
    }

    func refresh() {
        guard foreground, !interrupted else { return }
        run { try await self.makeReport() }
    }

    private func prepare() async throws {
        let granted: Bool
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            granted = await AVCaptureDevice.requestAccess(for: .video)
        } else { granted = AVCaptureDevice.authorizationStatus(for: .video) == .authorized }
        guard granted else { throw MeterError("카메라 권한이 필요합니다. 설정에서 BrightMeter의 카메라 접근을 허용하세요.") }
        try Task.checkCancellation()
        try await camera.prepare { [weak self] level in
            Task { @MainActor in
                guard let self, self.pressure != level else { return }
                self.pressure = level
                self.event("pressure_changed", [("system_pressure", level ?? "")])
            }
        }
    }

    private func makeReport() async throws {
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        var json: [String: Any] = ["device_model": machine, "ios_version": UIDevice.current.systemVersion,
                                   "app_version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? NSNull(),
                                   "git_commit": NSNull(), "active_format": NSNull(), "formats": [], "controls": NSNull(),
                                   "raw_pixel_formats": [], "bayer_pixel_formats": [], "test_capture": NSNull(), "error": NSNull()]
        cameraReady = false
        rawSize = nil
        do {
            try await prepare()
            let caps = try await camera.capabilities()
            try Task.checkCancellation()
            json.merge(caps.report) { _, new in new }
            nRange = caps.nRange
            minISO = caps.minISO
            if let range = caps.nRange, !range.contains(n) { n = range.lowerBound }
            if let problem = caps.problem { json["error"] = problem }
            if let bayer = caps.report["bayer_pixel_formats"] as? [String], !bayer.isEmpty {
                do {
                    let sample = try await camera.photo(roi: nil)
                    json["test_capture"] = sample.info.report
                    rawSize = CGSize(width: sample.info.width, height: sample.info.height)
                    if CFA(fourCC: sample.info.format) == nil {
                        message = "새 Bayer 형식 \(sample.info.format)입니다. F1 보고로 지원 여부를 확인하세요."
                    }
                } catch { json["test_capture"] = ["error": Self.reason(error)] }
            }
            cameraReady = caps.problem == nil
        } catch {
            json["error"] = Self.reason(error)
        }
        try Task.checkCancellation()
        reportData = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        report = String(decoding: reportData, as: UTF8.self)
        if let problem = json["error"] as? String { message = problem }
        try reportData.write(to: SessionFiles.documents.appending(component: "device.json"), options: .atomic)
    }

    func startSession() {
        guard session == nil, cameraReady, !interrupted else { return }
        run {
            self.message = ""
            try await self.makeReport()
            guard self.cameraReady else { return }
            let files = try SessionFiles(name: self.sessionName, report: self.reportData)
            self.session = files
            self.lastFolder = files.folder
            self.nextID = 1
            self.burstID = 0
            self.appliedN = nil
            self.appliedLens = nil
            self.lastShot = ""
            self.lastWarnings = []
            self.storageBlocked = false
            UIApplication.shared.isIdleTimerDisabled = true
            self.event("session_start", [("session", files.folder.lastPathComponent), ("roi_size", String(self.roiSize)),
                                         ("filter", self.filter)])
            try await self.apply(newSession: true)
        }
    }

    private func apply(newSession: Bool = false, reapplied: Bool = false) async throws {
        configured = false
        let requestN = reapplied ? (appliedN ?? n) : n
        let requestLens = reapplied ? (appliedLens ?? lens) : lens
        let result = try await camera.apply(n: requestN, lens: requestLens, newSession: newSession)
        try Task.checkCancellation()
        appliedN = requestN
        appliedLens = requestLens
        minISO = result.requestedISO
        readback = result.actual
        configured = true
        var settings = result.actual.fields
        settings["iso_requested"] = String(result.requestedISO)
        settings["exposure_s_requested"] = String(Exposure.seconds(n: requestN))
        event(reapplied ? "config_reapplied" : "config_applied", settings.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
    }

    func applyChanges() {
        guard session != nil, !interrupted else { return }
        run { try await self.apply() }
    }

    func shoot() {
        guard canShoot, let count = Int(burstCount), let session, let minISO else { return }
        run {
            self.message = ""
            if self.delay > 0 { try await Task.sleep(for: .seconds(self.delay)) }
            self.burstID += 1
            for index in 1...count {
                try Task.checkCancellation()
                let id = self.nextID
                self.nextID += 1
                do {
                    let shot = try await self.camera.photo(roi: self.roiSize)
                    try Task.checkCancellation()
                    var record = try CaptureRecord(shot: shot, id: id, burst: self.burstID, index: index, iso: minISO,
                                                   n: self.n, filter: self.filter, clock: session.clock)
                    await record.storeDNG(shot.data, id: id, folder: session.folder)
                    do { try session.capture(record.fields) }
                    catch {
                        self.storageBlocked = true
                        throw MeterError("captures.csv 기록 실패 · \(error.localizedDescription)")
                    }
                    self.readback = shot.actual
                    let green = record.greenPercent.map { String(format: "%.2f%%", $0) } ?? "계산 불가"
                    self.lastShot = "#\(id) · \(index)/\(count) · G \(green)"
                    self.lastWarnings = record.notes
                } catch {
                    let reason = error is CancellationError ? "interrupted" : Self.reason(error)
                    self.event("capture_failed", [("capture_id", String(id)), ("reason", reason)])
                    self.message = "#\(id) 촬영 실패 · \(reason)"
                    return
                }
            }
        }
    }

    func endSession() {
        guard session != nil, !busy else { return }
        event("session_end")
        session = nil
        readback = nil
        configured = false
        UIApplication.shared.isIdleTimerDisabled = false
        sessionName = MeterClock().sessionName(Date())
    }

    func background() {
        foreground = false
        interrupt(reason: "background")
    }

    func active() {
        foreground = true
        recoverIfReady()
    }

    private func interrupt(reason: String) {
        guard !interrupted else { return }
        interrupted = true
        configured = false
        recoveryPending = true
        operation?.cancel()
        event("interrupted", [("reason", reason)])
    }

    private func recoverIfReady() {
        guard started, recoveryPending, foreground, !busy, !camera.session.isInterrupted else { return }
        recoveryPending = false
        interrupted = false
        run {
            self.event("resumed")
            if self.session != nil {
                try await self.prepare()
                try await self.apply(reapplied: true)
            } else { try await self.makeReport() }
        }
    }

    func share() {
        guard let folder = lastFolder, session == nil else { return }
        run { self.shareItem = ShareItem(url: try await SessionFiles.shareArchive(folder: folder)) }
    }
}

struct ShareItem: Identifiable {
    let url: URL
    var id: URL { url }
}
