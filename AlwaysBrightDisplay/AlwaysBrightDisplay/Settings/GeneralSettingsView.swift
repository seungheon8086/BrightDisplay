import AppIntegration
import SwiftUI

/// 설정 창 "일반" 탭: N100, "macOS 자동 밝기를 따름", "부스트할 때 XDR 끄기"(#104). 메뉴의 "설정" 접힘에 있던 것을 옮겼다. (#63 C2)
/// 컨트롤러의 `setNativeMaxNits`, `setFollowsSystemAutoBrightness`를 그대로 쓴다. 입력 검사와 오류 문구도 같다.
/// 아래의 "시작" 상자에는 시작할 때 밝기와 로그인 시 자동 실행이 있다(#84). 시작할 때 밝기는 컨트롤러의 `setStartBrightness`가 저장한다.
/// 그 아래 "HDR" 상자에는 HDR 표시 범위가 있다(#84). `setHDRIndicator`가 저장하고 바로 적용한다.
/// 로그인 시 자동 실행의 켜짐 여부는 시스템 값을 `LoginItemModel`이 읽어 온다.
/// 맨 아래 "긴급 해제" 상자에는 긴급 해제 단축키를 녹화하는 칸이 있다(#90). 등록과 저장은 `EmergencyHotKeyModel`이 한다.
struct GeneralSettingsView: View {
    let controller: BrightnessController
    let loginItem: LoginItemModel
    let emergencyHotKey: EmergencyHotKeyModel

    @State private var nitsText: String
    @State private var nitsIsNotANumber = false
    @FocusState private var nitsIsFocused: Bool

    init(controller: BrightnessController, loginItem: LoginItemModel, emergencyHotKey: EmergencyHotKeyModel) {
        self.controller = controller
        self.loginItem = loginItem
        self.emergencyHotKey = emergencyHotKey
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
                Divider()
                SettingsRow(title: MenuTexts.switchesPresetTitle, caption: MenuTexts.switchesPresetNote) {
                    // 바꾸면 엔진을 새로 만든다(E3). 옛 엔진이 프리셋을 되돌리는 동안 새 엔진 확인이 잠시 늦을 수 있다(F8).
                    Toggle(MenuTexts.switchesPresetTitle, isOn: Binding(
                        get: { controller.settings.switchesPresetWhileBoosting },
                        set: { controller.setSwitchesPresetWhileBoosting($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
            SettingsNote(text: "이 셋을 바꾸면 부스트가 꺼지고 엔진을 다시 확인합니다.")

            SettingsSectionTitle(title: "시작")
                .padding(.top, 8)
            SettingsBox(spacing: 0, padding: 0) {
                SettingsRow(title: MenuTexts.startBrightnessTitle) {
                    // 바꾸면 바로 저장한다. 부스트를 끄거나 엔진을 다시 확인하지 않는다(다음 시작부터 적용).
                    Picker(MenuTexts.startBrightnessTitle, selection: Binding(
                        get: { controller.settings.startBrightness },
                        set: { controller.setStartBrightness($0) }
                    )) {
                        ForEach(StartBrightness.allCases, id: \.self) { choice in
                            Text(MenuTexts.startBrightness(choice)).tag(choice)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                Divider()
                SettingsRow(title: "로그인 시 자동 실행") {
                    Toggle("로그인 시 자동 실행", isOn: Binding(
                        get: { loginItem.isOn },
                        set: { loginItem.setOn($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                if let problem = loginItem.problem {
                    loginItemProblemRow(problem)
                }
            }
            SettingsNote(text: "켜면 시스템 설정 → 일반 → 로그인 항목에 이 앱이 들어갑니다.")
            SettingsNote(text: MenuTexts.startBrightnessNote)

            SettingsSectionTitle(title: "HDR")
                .padding(.top, 8)
            SettingsBox(spacing: 0, padding: 0) {
                SettingsRow(title: MenuTexts.hdrIndicatorTitle) {
                    // 바꾸면 바로 저장하고 바로 적용한다. 부스트를 끄거나 엔진을 다시 확인하지 않는다.
                    Picker(MenuTexts.hdrIndicatorTitle, selection: Binding(
                        get: { controller.settings.hdrIndicator },
                        set: { controller.setHDRIndicator($0) }
                    )) {
                        ForEach(HDRIndicatorScope.allCases, id: \.self) { scope in
                            Text(MenuTexts.hdrIndicator(scope)).tag(scope)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
            SettingsNote(text: MenuTexts.hdrIndicatorNote)

            SettingsSectionTitle(title: "긴급 해제")
                .padding(.top, 8)
            SettingsBox(spacing: 0, padding: 0) {
                SettingsRow(title: MenuTexts.emergencyHotKeyTitle) {
                    EmergencyHotKeyRecorder(model: emergencyHotKey)
                }
                EmergencyHotKeyHint(model: emergencyHotKey)
            }
            SettingsNote(text: MenuTexts.emergencyHotKeyNote)
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 24, trailing: 24))
        .frame(width: SettingsLayout.width, alignment: .leading)
        .onAppear {
            refreshNitsText()
            // 탭이 보일 때 시스템의 현재 값을 읽는다. 시스템 설정에서 바꿨을 수 있다.
            loginItem.refresh()
        }
        // 설정 창에는 "확인" 버튼이 없으니 칸을 벗어날 때도 입력을 받아들인다.
        .onChange(of: nitsIsFocused) { _, isFocused in
            if !isFocused { commitNits() }
        }
    }

    /// 토글 아래 한 줄. 허락 필요는 주황 + 단추, 나머지는 빨강.
    private func loginItemProblemRow(_ problem: LoginItemProblem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(MenuTexts.loginItemProblem(problem))
                .font(.system(size: 11))
                .foregroundStyle(problem == .needsApproval ? Color.orange : Color.red)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if problem == .needsApproval {
                Button(MenuTexts.openLoginItems) { loginItem.openSystemSettings() }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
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
