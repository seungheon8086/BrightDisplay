import AVFoundation
import AVKit
import MeterCore
import SwiftUI

@main
struct BrightMeterApp: App {
    @StateObject private var model = MeterModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            MeterView(model: model)
                .task { model.launch() }
                .onChange(of: phase) { _, phase in
                    if phase == .background { model.background() }
                    if phase == .active { model.active() }
                }
        }
    }
}

struct MeterView: View {
    @ObservedObject var model: MeterModel
    @State private var showReport = false
    @State private var filterChoice = "none"
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Form {
                if model.cameraReady || model.session != nil {
                    Section {
                        CameraPreview(session: model.camera.session, rawSize: model.rawSize, roi: model.roiSize)
                            .frame(height: 220)
                            .listRowInsets(EdgeInsets())
                        if let session = model.session {
                            LabeledContent("세션", value: session.folder.lastPathComponent)
                        }
                    }
                    sessionSettings
                    exposureSettings
                    if model.session != nil { captureControls }
                }
                if !model.message.isEmpty { Text(model.message).foregroundStyle(.orange) }
                if model.interrupted { Text("카메라가 중단되었습니다. 복구를 기다리는 중입니다.") }
                Section("카메라 능력 보고 (F1)") {
                    Button("보고 다시 측정") { editing = false; model.refresh() }
                        .disabled(model.busy || model.interrupted)
                    if !model.report.isEmpty {
                        if model.cameraReady {
                            DisclosureGroup("device.json 보기", isExpanded: $showReport) { reportText }
                        } else { reportText }
                    }
                }
                if model.session == nil, let folder = model.lastFolder {
                    Button { model.share() } label: {
                        Label("\(folder.lastPathComponent) 공유", systemImage: "square.and.arrow.up")
                    }.disabled(model.busy)
                }
            }
            .navigationTitle("BrightMeter")
            .onCameraCaptureEvent(isEnabled: model.canShoot, defaultSoundDisabled: false) { event in
                if event.phase == .ended { model.shoot() }
            }
            .toolbar {
                if model.busy { ToolbarItem(placement: .topBarTrailing) { ProgressView() } }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("완료") { editing = false }
                }
            }
            .sheet(item: $model.shareItem) { ActivitySheet(url: $0.url) }
        }
    }

    private var reportText: some View {
        Text(model.report).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
    }

    private var sessionSettings: some View {
        Section("세션 설정") {
            Group {
                TextField("세션 이름", text: $model.sessionName).focused($editing)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                Picker("ROI 한 변 (RAW 화소)", selection: $model.roiSize) {
                    ForEach([256, 512, 1024], id: \.self) { Text("\($0)").tag($0) }
                }
                Picker("필터", selection: $filterChoice) {
                    ForEach(["none", "ND4", "ND8", "ND16", "직접 입력"], id: \.self) { Text($0) }
                }.onChange(of: filterChoice) { _, choice in model.filter = choice == "직접 입력" ? "" : choice }
                if filterChoice == "직접 입력" {
                    TextField("필터 이름", text: $model.filter).focused($editing)
                }
            }.disabled(model.session != nil || model.busy)
            if model.session == nil {
                Button("세션 시작") { editing = false; model.startSession() }
                    .disabled(!model.cameraReady || model.busy || model.interrupted || model.filter.isEmpty || model.sessionName.isEmpty)
            } else {
                Button("세션 끝내기") { model.endSession() }.disabled(model.busy)
            }
        }
    }

    private var exposureSettings: some View {
        Section("고정 설정") {
            if let iso = model.minISO { LabeledContent("요청 ISO", value: String(iso)) }
            if let range = model.nRange {
                Stepper("요청 노출 \(model.n)/120초", value: $model.n, in: range)
            }
            LabeledContent("요청 렌즈 위치", value: String(format: "%.2f", model.lens))
            Slider(value: $model.lens, in: 0...1, step: 0.01) { Text("렌즈 위치") }
            if model.session != nil { Button("설정 적용") { model.applyChanges() } }
            if let actual = model.readback {
                LabeledContent("실제 ISO", value: String(actual.iso))
                LabeledContent("실제 노출 (초)", value: String(actual.exposure))
                LabeledContent("실제 렌즈 위치", value: String(actual.lens))
                let wb = actual.gains
                LabeledContent("실제 WB (R / G / B)", value: "\(wb.redGain) / \(wb.greenGain) / \(wb.blueGain)")
                if model.readbackDiffers { Text("실제 ISO 또는 노출 시간이 요청과 1% 넘게 다릅니다.").foregroundStyle(.orange) }
            }
        }.disabled(model.busy || model.interrupted)
    }

    private var captureControls: some View {
        Section("촬영") {
            HStack {
                Text("연속 장수")
                TextField("장수", text: $model.burstCount).keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing).focused($editing)
            }.disabled(model.busy)
            Picker("타이머", selection: $model.delay) {
                Text("즉시").tag(0)
                Text("2초").tag(2)
                Text("5초").tag(5)
            }.pickerStyle(.segmented).disabled(model.busy)
            Button { editing = false; model.shoot() } label: { Label("촬영", systemImage: "camera") }
                .disabled(!model.canShoot)
            if !model.lastShot.isEmpty { Text(model.lastShot).monospacedDigit() }
            ForEach(model.lastWarnings, id: \.self) { Text($0).foregroundStyle(.orange) }
            LabeledContent("발열", value: model.thermal ?? "알 수 없음")
                .foregroundStyle(model.thermal == "nominal" ? Color.primary : .orange)
            LabeledContent("시스템 부하", value: model.pressure ?? "알 수 없음")
                .foregroundStyle(model.pressure == "nominal" ? Color.primary : .orange)
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let rawSize: CGSize?
    let roi: Int

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.rawSize = rawSize
        view.roi = roi
        view.setNeedsLayout()
    }
}

private final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var rawSize: CGSize?
    var roi = 512
    private let outline = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        outline.strokeColor = UIColor.systemYellow.cgColor
        outline.fillColor = UIColor.clear.cgColor
        outline.lineWidth = 1.5
        layer.addSublayer(outline)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let connection = preview.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        guard let rawSize, let region = try? ROI(width: Int(rawSize.width), height: Int(rawSize.height), size: roi) else {
            outline.path = nil
            return
        }
        let box = CGRect(x: CGFloat(region.x) / rawSize.width, y: CGFloat(region.y) / rawSize.height,
                         width: CGFloat(roi) / rawSize.width, height: CGFloat(roi) / rawSize.height)
        outline.path = UIBezierPath(rect: preview.layerRectConverted(fromMetadataOutputRect: box)).cgPath
    }
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        return sheet
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
