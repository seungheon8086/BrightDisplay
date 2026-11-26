import AppIntegration
import AppKit
import SwiftUI

/// 메뉴바 메뉴. 위에서부터: 2색 슬라이더, 엔진 상태, HDR 표시, 최근 알림, 키 권한, 긴급 해제, 설정, 종료. (FR-1, FR-5, FR-6)
/// 밝기 %는 숫자로 보이지 않는다.
struct MenuView: View {
    let controller: BrightnessController

    @State private var nitsText = ""
    @State private var nitsIsNotANumber = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AlwaysBrightDisplay")
                .font(.headline)

            TwoToneSlider(value: Binding(
                get: { controller.position },
                set: { controller.menuSliderMoved(to: $0) }
            ))

            VStack(alignment: .leading, spacing: 4) {
                Text(MenuTexts.engineStatus(controller.engineStatus))
                    .font(.callout)
                if controller.engineStatus == .yieldedToHDR {
                    Label("HDR 화면이 보여 밝기를 잠시 낮췄습니다", systemImage: "sun.max.trianglebadge.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(.orange)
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

            settingsSection

            Divider()

            Button("종료") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .padding()
        .frame(width: 300)
        .onAppear(perform: opened)
        // 메뉴 창이 다시 열릴 때(키 창이 될 때)도 알린다. 컨트롤러가 짧은 간격으로 거른다.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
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

    private var settingsSection: some View {
        DisclosureGroup("설정") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("N100 (nit)")
                    Spacer()
                    TextField("500", text: $nitsText)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                        .onSubmit(commitNits)
                }
                .help("macOS 최대 밝기에서의 SDR 흰색 밝기입니다. 측정값이 아니라 예상값입니다.")
                if nitsIsNotANumber {
                    Text("숫자를 입력해 주세요").font(.caption).foregroundStyle(.red)
                } else if let error = controller.nativeMaxNitsError {
                    Text(MenuTexts.nativeMaxNitsError(error)).font(.caption).foregroundStyle(.red)
                }

                Toggle("macOS 자동 밝기를 따름", isOn: Binding(
                    get: { controller.settings.followsSystemAutoBrightness },
                    set: { controller.setFollowsSystemAutoBrightness($0) }
                ))
            }
            .padding(.top, 6)
        }
    }

    private func opened() {
        nitsText = Self.format(controller.settings.nativeMaxNits)
        nitsIsNotANumber = false
        controller.menuOpened()
    }

    private func commitNits() {
        guard let value = Double(nitsText.trimmingCharacters(in: .whitespaces)) else {
            nitsIsNotANumber = true
            return
        }
        nitsIsNotANumber = false
        if controller.setNativeMaxNits(value) {
            nitsText = Self.format(value)
        }
    }

    private static func format(_ value: Double) -> String {
        String(format: "%g", value)
    }
}
