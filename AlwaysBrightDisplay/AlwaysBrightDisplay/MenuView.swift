import AppIntegration
import AppKit
import SwiftUI

/// 메뉴바 메뉴. 위에서부터: 2색 슬라이더, 엔진 상태, HDR 표시, 최근 알림, 키 권한, 긴급 해제, 설정…, 종료. (FR-1, FR-5, FR-6)
/// N100과 자동 밝기 설정은 설정 창(일반 탭)으로 옮겼다. 여기에는 설정 창을 여는 버튼만 있다.
/// 밝기 %는 숫자로 보이지 않는다.
struct MenuView: View {
    let controller: BrightnessController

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
                if controller.engineStatus == .yieldedToHDR {
                    Label(MenuTexts.hdrYielded, systemImage: MenuBarIcon.yieldedSymbol)
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if controller.hdrVisibleOutsideBoost {
                    // 부스트하지 않는 동안 HDR 화면이 보인다(설정 "HDR 표시: 항상"). 앱이 한 일이 아니라 "보인다"는 알림이라 경고색이 아니다.
                    Label(MenuTexts.hdrVisible, systemImage: MenuBarIcon.hdrVisibleSymbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let notice = controller.latestNotice {
                    Text(MenuTexts.notice(notice))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            keySection

            Button("긴급 해제") { controller.emergencyRelease() }
                .help("원래 밝기로 바로 돌아갑니다 (⌃⌥⌘B)")

            Divider()

            Button("설정…", action: openSettings)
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
    private func openSettings() {
        (hostWindow ?? NSApp.keyWindow)?.close()
        SettingsWindowController.shared.show()
    }

    private func opened() {
        controller.menuOpened()
    }
}
