import AppKit
import CoreMedia
import ScreenCaptureKit

/// `record` 한 번에 쓰는 것들(줄무늬 창, 키 탭, 창 목록 타이머, 화면 스트림)을 묶어 시작하고 멈춘다.
/// 어떤 길로 끝나도(성공, 실패, quit) 모두 멈추게 `shutdown()`을 한 곳에 둔다.
@MainActor
final class RecordSession {
    enum Failure: Error, CustomStringConvertible {
        case noDisplay
        case stripeWindowNotShareable
        case screenCaptureKit(String)
        case noBaseline

        var description: String {
            switch self {
            case .noDisplay: "기억한 창 틀이 어느 화면 안에도 없다"
            case .stripeWindowNotShareable: "줄무늬 창을 ScreenCaptureKit이 찾지 못했다(2초 기다림)"
            case .screenCaptureKit(let reason): "화면 스트림 실패: \(reason)"
            case .noBaseline: "기준 배경 프레임이 3초 안에 오지 않았다"
            }
        }
    }

    /// `finish()`가 돌려주는 날 기록.
    struct Raw: Sendable {
        var startNs: UInt64
        var readyNs: UInt64?
        var endNs: UInt64
        var seconds: Double
        var stripes: Bool
        var region: CGRect
        var capsule: CGRect
        var captured: FrameSink.Captured
        var windows: WindowLogger
        var keys: KeyTap.Result
        var tapPlacement: String?
    }

    let windowFrame: CGRect
    let seconds: Double
    let stripes: Bool

    private(set) var region = CGRect.null
    private(set) var capsule = CGRect.null
    private(set) var keyPlacement: KeyTap.Placement?
    /// 줄무늬 창이 정한 자리에 있는지(창 서버가 옮겼으면 설명이 들어 있다). stripes가 아니면 nil.
    private(set) var stripeNote: String?
    private(set) var startNs: UInt64 = 0
    private var readyNs: UInt64?
    private var finished = false

    private let keyTap = KeyTap()
    private var poller: WindowPoller?
    private var sink: FrameSink?
    private var stream: SCStream?
    private var stripe: StripeWindow?

    init(windowFrame: CGRect, seconds: Double, stripes: Bool) {
        self.windowFrame = windowFrame
        self.seconds = seconds
        self.stripes = stripes
    }

    // MARK: 시작

    /// 줄무늬 창(stripes일 때)을 띄우고 키 탭, 창 목록 기록, 화면 스트림을 시작한다. 실패하면 모두 멈추고 던진다.
    func start() async throws {
        do {
            try await startAll()
        } catch {
            shutdown()
            throw error
        }
    }

    private func startAll() async throws {
        let first = try await content()
        guard let index = RegionFrame.bestDisplayIndex(for: windowFrame, displays: first.displays.map(\.frame)),
              let region = RecordGeometry.region(around: windowFrame, within: first.displays[index].frame)
        else { throw Failure.noDisplay }
        let displayID = first.displays[index].displayID
        self.region = region
        capsule = RecordGeometry.capsuleFrame(windowFrame: windowFrame)

        var stripeWindow: SCWindow?
        var latest = first
        if stripes {
            let window = StripeWindow(regionInWindowList: region)
            stripe = window
            window.show()
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(100))
                latest = try await content()
                stripeWindow = latest.windows.first { $0.windowID == CGWindowID(window.windowNumber) }
                if stripeWindow != nil { break }
            }
            guard stripeWindow != nil else { throw Failure.stripeWindowNotShareable }
            let wanted = window.wantedFrame, actual = window.actualFrame
            stripeNote = actual == wanted ? "정한 자리" : "창 서버가 옮김: 정한 \(wanted) → 지금 \(actual)"
        } else {
            latest = try await content()
        }
        guard let display = latest.displays.first(where: { $0.displayID == displayID }) else { throw Failure.noDisplay }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = latest.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: stripeWindow.map { [$0] } ?? [])
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = RegionFrame.relative(region, to: display.frame)
        configuration.width = Int(region.width)  // 1배: 화소 = pt
        configuration.height = Int(region.height)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        configuration.capturesAudio = false
        configuration.queueDepth = 8
        configuration.captureDynamicRange = .SDR
        configuration.colorSpaceName = CGColorSpace.sRGB

        // 기록 시작 = 0. 세 기록을 이 시각 직전에 함께 시작한다.
        let start = MachClock.nowNanoseconds()
        startNs = start
        let masks = RecordMasks.make(capsule: capsule, region: region, imageWidth: Int(region.width), imageHeight: Int(region.height))
        let sink = FrameSink(startNs: start, masks: masks, stripes: stripes)
        self.sink = sink
        keyPlacement = keyTap.start()
        let poller = WindowPoller(region: region, ownPID: ownPID, startNs: start)
        self.poller = poller
        poller.start()

        do {
            let stream = SCStream(filter: filter, configuration: configuration, delegate: sink)
            try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue)
            self.stream = stream
            try await stream.startCapture()
        } catch {
            throw Failure.screenCaptureKit(error.localizedDescription)
        }
    }

    private func content() async throws -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw Failure.screenCaptureKit(error.localizedDescription)
        }
    }

    // MARK: 기준 배경과 준비

    /// 첫 완성 프레임(기준 배경)이 올 때까지 기다린다. 시간 안에 안 오면 `noBaseline`.
    func waitForBaseline(timeout: Duration = .seconds(3)) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if let message = sink?.error { throw Failure.screenCaptureKit(message) }
            if sink?.hasBaseline == true { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        throw Failure.noBaseline
    }

    /// "지금 밝기 키를 누르라"를 낸 때. 이 앞에 눌린 키는 요약이 "준비 중 눌림"으로 알린다.
    func markReady() {
        readyNs = MachClock.nowNanoseconds()
    }

    // MARK: 끝

    /// 모두 멈추고 날 기록을 돌려준다.
    func finish() async -> Raw {
        let endNs = MachClock.nowNanoseconds()
        let keys = keyTap.stop()
        let windows = poller?.stop() ?? WindowLogger(region: region, ownPID: ProcessInfo.processInfo.processIdentifier)
        poller = nil
        if let stream { try? await stream.stopCapture() }
        stream = nil
        stripe?.close()
        stripe = nil
        finished = true
        return Raw(
            startNs: startNs, readyNs: readyNs, endNs: endNs, seconds: seconds, stripes: stripes, region: region, capsule: capsule,
            captured: sink?.snapshot ?? FrameSink.Captured(), windows: windows, keys: keys, tapPlacement: keyPlacement?.rawValue
        )
    }

    /// 실패했을 때: 모두 멈추고 기록은 버린다. 여러 번 불러도 안전하다.
    func shutdown() {
        _ = keyTap.stop()
        _ = poller?.stop()
        poller = nil
        if let stream {
            // 비동기 멈춤은 기다릴 수 없는 길(quit)도 있어 짧게 기다린다.
            let done = DispatchSemaphore(value: 0)
            stream.stopCapture { _ in done.signal() }
            _ = done.wait(timeout: .now() + 0.5)
        }
        stream = nil
        stripe?.close()
        stripe = nil
    }

    /// quit·SIGINT·EOF처럼 동기로 끝내야 할 때. 이미 끝난 세션이면 아무것도 하지 않는다.
    func abort() {
        guard !finished else { return }
        finished = true
        shutdown()
    }
}
