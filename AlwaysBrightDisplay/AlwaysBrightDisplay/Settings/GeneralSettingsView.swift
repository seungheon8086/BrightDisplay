import AppIntegration
import SwiftUI

/// 설정 창 "일반" 탭: N100과 "macOS 자동 밝기를 따름". 메뉴의 "설정" 접힘에 있던 것을 옮겼다. (#63 C2)
/// 컨트롤러의 `setNativeMaxNits`, `setFollowsSystemAutoBrightness`를 그대로 쓴다. 입력 검사와 오류 문구도 같다.
struct GeneralSettingsView: View {
    let controller: BrightnessController

    @State private var nitsText: String
    @State private var nitsIsNotANumber = false
    @FocusState private var nitsIsFocused: Bool

    init(controller: BrightnessController) {
        self.controller = controller
        _nitsText = State(initialValue: Self.format(controller.settings.nativeMaxNits))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionTitle(title: "밝기")
            SettingsBox(spacing: 0, padding: 0) {
                SettingsRow(
                    title: "N100 (nit)",
                    caption: "macOS 최대 밝기에서의 SDR 흰색 밝기입니다. 측정값이 아니라 예상값입니다."
                ) {
                    TextField("500", text: $nitsText)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                        .focused($nitsIsFocused)
                        .onSubmit(commitNits)
                }
                if nitsIsNotANumber {
                    errorText("숫자를 입력해 주세요")
                } else if let error = controller.nativeMaxNitsError {
                    errorText(MenuTexts.nativeMaxNitsError(error))
                }
                Divider()
                SettingsRow(title: "macOS 자동 밝기를 따름") {
                    Toggle("macOS 자동 밝기를 따름", isOn: Binding(
                        get: { controller.settings.followsSystemAutoBrightness },
                        set: { controller.setFollowsSystemAutoBrightness($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
            SettingsNote(text: "이 둘을 바꾸면 부스트가 꺼지고 엔진을 다시 확인합니다.")
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 24, trailing: 24))
        .frame(width: SettingsLayout.width, alignment: .leading)
        .onAppear(perform: refreshNitsText)
        // 설정 창에는 "확인" 버튼이 없으니 칸을 벗어날 때도 입력을 받아들인다.
        .onChange(of: nitsIsFocused) { _, isFocused in
            if !isFocused { commitNits() }
        }
    }

    private func errorText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.red)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
    }

    private func refreshNitsText() {
        nitsText = Self.format(controller.settings.nativeMaxNits)
        nitsIsNotANumber = false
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
