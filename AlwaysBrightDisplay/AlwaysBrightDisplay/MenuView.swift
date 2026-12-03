import AppIntegration
import AppKit
import SwiftUI

/// 메뉴바 메뉴. 위에서부터: 2색 슬라이더, 엔진 상태(진단에서 부스트 기능이 없으면 한 줄 더), HDR 표시,
/// XDR 토글(XDR·P3-500일 때만), 그 밖의 프리셋 경고, 최근 알림, 키 권한, 긴급 해제, 문제 알리기…, 설정…, 종료. (FR-1, FR-5, FR-6, #104)
/// 엔진 상태 줄 바로 아래에는 시험하지 않은 기종일 때만 회색 "실험적 지원 기종" 줄이 한 줄 더 있다.
/// N100과 자동 밝기 설정은 설정 창(일반 탭)으로 옮겼다. 여기에는 설정 창을 여는 버튼만 있다.
/// 밝기 %는 숫자로 보이지 않는다.
struct MenuView: View {
    let controller: BrightnessController
    /// 긴급 해제 단추 오른쪽에 지금 등록된 단축키를 보이려고 든다(#90).
    let emergencyHotKey: EmergencyHotKeyModel
    /// 앱 시작 때 돌린 진단에서 부스트에 필요한 이름이 없으면 한 줄을 보이려고 든다(#101).
    let diagnostics: DiagnosticsModel

    /// 이 메뉴가 들어 있는 창(`MenuBarExtra`의 창). 설정 창·색 패널이 키 창이 되는 것을 "메뉴를 열었다"로 오해하지 않으려고 안다.
    @State private var hostWindow: NSWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AlwaysBrightDisplay")
                .font(.headline)

            TwoToneSlider(
                value: Binding(
                    get: { controller.position },
                    set: { controller.menuSliderMoved(to: $0) }
                ),
                boostColor: boostColor
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(MenuTexts.engineStatus(controller.engineStatus))
                    .font(.callout)
                if controller.modelSupport == .experimental, let model = controller.modelIdentifier {
                    // 시험하지 않은 XDR MacBook Pro. 알림 창 없이 한 줄만 보인다(PR 2, Q4).
                    Text(MenuTexts.experimentalModel(model))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if controller.engineStatus == .yieldedToHDR {
                    Label(MenuTexts.hdrYielded, systemImage: MenuBarIcon.yieldedSymbol)
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if controller.engineStatus == .boosting, controller.hdrVisibleDuringBoost {
                    // 부스트 중 HDR이 보이지만 엔진이 물러나지 않는다(P3-500 등). 부스트 밖 HDR 줄과 같은 모양이다.
                    Label(MenuTexts.hdrVisibleWhileBoosting, systemImage: MenuBarIcon.hdrVisibleSymbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if controller.hdrVisibleOutsideBoost {
                    // 부스트하지 않는 동안 HDR 화면이 보인다(설정 "HDR 표시: 항상"). 앱이 한 일이 아니라 "보인다"는 알림이라 경고색이 아니다.
                    Label(MenuTexts.hdrVisible, systemImage: MenuBarIcon.hdrVisibleSymbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                xdrToggleRow
                if controller.isOnUnsupportedPreset {
                    // 진단 문제 줄과 같은 경고 모양. 색만 주황이다(F6).
                    Label(MenuTexts.unsupportedPreset, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let notice = controller.latestNotice {
                    Text(MenuTexts.notice(notice))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if diagnostics.startupBoostProblem {
                    // macOS가 바뀌어 부스트에 필요한 이름이 사라진 경우. 평소에는 보이지 않는다.
                    Label(MenuTexts.diagnosticsStartupProblem, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(MenuTexts.openDiagnostics) { openSettings(tab: .diagnostics) }
                        .controlSize(.small)
                }
            }

            keySection

            // 단축키는 보여 주기만 한다. `.keyboardShortcut`을 쓰면 메뉴가 열려 있을 때만 듣는 앱 안 단축키가 되어 버린다.
            // 진짜 전역 단축키는 `EmergencyHotKeyModel`이 등록한다.
            Button { controller.emergencyRelease() } label: {
                HStack {
                    Text("긴급 해제")
                    Spacer(minLength: 8)
                    Text(MenuTexts.emergencyHotKeyShortcut(emergencyHotKey.activeCombo))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // 단추가 내용 폭으로 줄지 않게 메뉴 폭을 채운다. 그래야 조합이 오른쪽 끝에 붙는다.
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .help(MenuTexts.emergencyReleaseHelp(emergencyHotKey.activeCombo))

            Divider()

            // 기종과 상관없이 늘 보인다. GitHub Issue 양식을 브라우저로 연다(PR 2, Q5).
            Button(MenuTexts.reportProblem) { openProblemReport() }

            Button("설정…") { openSettings() }
                .keyboardShortcut(",")

            Divider()

            Button("종료") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .padding()
        .frame(width: 300)
        .background(HostWindowReader { hostWindow = $0 })
        .onAppear(perform: opened)
        // 메뉴 창이 다시 열릴 때(키 창이 될 때)도 알린다. 컨트롤러가 짧은 간격으로 거른다.
        // 창을 아직 모르면(처음 몇 순간) 어느 창이든 받는다. 아는 뒤에는 이 메뉴 창만 받는다.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            if let hostWindow, notification.object as? NSWindow !== hostWindow { return }
            controller.menuOpened()
        }
    }

    // MARK: - XDR 토글 (#104)

    /// `hidden`이면 줄이 없다. 전환 중이면 잠그고 목표 쪽 값으로 보인다.
    @ViewBuilder
    private var xdrToggleRow: some View {
        if let isOn = xdrToggleIsOn {
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(MenuTexts.xdrToggleTitle)
                        .font(.callout)
                    Spacer(minLength: 8)
                    Toggle(MenuTexts.xdrToggleTitle, isOn: Binding(
                        get: { isOn },
                        set: { controller.setXDR($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(xdrToggleIsLocked)
                }
                Text(MenuTexts.xdrToggleNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 토글이 보일 값. `hidden`이면 nil(줄을 보이지 않는다).
    private var xdrToggleIsOn: Bool? {
        switch controller.xdrToggle {
        case .hidden: nil
        case .on: true
        case .off: false
        case .switching(let target): target
        }
    }

    private var xdrToggleIsLocked: Bool {
        if case .switching = controller.xdrToggle { true } else { false }
    }

    // MARK: - 키 권한

    @ViewBuilder
    private var keySection: some View {
        if let problem = MenuTexts.keyProblem(controller.keyStatus) {
            VStack(alignment: .leading, spacing: 4) {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if controller.keyStatus == .permissionDenied {
                    Button("시스템 설정 열기", action: openAccessibilitySettings)
                } else {
                    Button("다시 켜기") { controller.restartKeyInput() }
                }
            }
        }
    }

    private func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        if let url { NSWorkspace.shared.open(url) }
    }

    // MARK: - 설정

    /// 슬라이더 오른쪽 절반(부스트 구간)의 색. 설정 창의 "메뉴 슬라이더에도 같은 색"을 따른다.
    private var boostColor: Color {
        switch controller.settings.osd.menuSliderBoostColor {
        case .systemOrange: .orange
        case .custom(let rgba): Color(rgba)
        }
    }

    /// 메뉴 창을 닫고 설정 창을 연다. 메뉴 창을 아직 모르면 키 창(버튼을 누른 순간에는 메뉴 창이다)을 닫는다.
    /// - Parameter tab: 이 탭으로 연다. nil이면 마지막에 보던 탭
    private func openSettings(tab: SettingsWindowController.Tab? = nil) {
        (hostWindow ?? NSApp.keyWindow)?.close()
        SettingsWindowController.shared.show(tab: tab)
    }

    /// 메뉴 창을 닫고 Issue 양식을 연다. 기종·macOS·N100만 주소에 담고, 진단 글은 사용자가 진단 탭에서 복사해 붙인다.
    private func openProblemReport() {
        (hostWindow ?? NSApp.keyWindow)?.close()
        if let url = controller.problemReportURL() { NSWorkspace.shared.open(url) }
    }

    private func opened() {
        controller.menuOpened()
    }
}
