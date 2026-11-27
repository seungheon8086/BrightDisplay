// 구성과 문구는 MonitorTool/MonitorTool/Settings/AppearanceSettingsView.swift의 `ItemColorRow`
// (MonitorTool 커밋 38440ec, 사용자 본인 코드)를 따라 이 앱의 OSD 항목으로 다시 썼다.

import AppIntegration
import SwiftUI

/// 설정 창 "OSD 표시" 탭: 접근성, 막대 색, 표시 위치. (#63 C2, #75)
/// 값 잇기와 미리 보기는 `OSDSettingsEditor`가 한다. "이 탭 기본으로"는 이 탭의 항목만 되돌린다.
struct OSDDisplaySettingsView: View {
    let editor: OSDSettingsEditor

    @State private var system = SystemAccessibilityStatus()

    init(controller: BrightnessController) {
        editor = OSDSettingsEditor(controller: controller)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            accessibilitySection
            barSection
            displaySection
            OSDSettingsFooter(editor: editor, isDefault: editor.osd.displayIsDefault) { $0.resetDisplay() }
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 24, trailing: 24))
        .frame(width: SettingsLayout.width, alignment: .leading)
    }

    // MARK: - 접근성

    private var accessibilitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionTitle(title: "접근성")
            SettingsBox(spacing: 0, padding: 0) {
                SettingsRow(title: "투명도 줄이기 따르기", caption: Self.systemState(system.reduceTransparency)) {
                    Toggle("투명도 줄이기 따르기", isOn: editor.binding(\.followsReduceTransparency))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Divider()
                SettingsRow(title: "대비 증가 따르기", caption: Self.systemState(system.increaseContrast)) {
                    Toggle("대비 증가 따르기", isOn: editor.binding(\.followsIncreaseContrast))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Divider()
                SettingsRow(title: "동작 줄이기 따르기", caption: Self.systemState(system.reduceMotion)) {
                    Toggle("동작 줄이기 따르기", isOn: editor.binding(\.followsReduceMotion))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
            SettingsNote(text: "시스템 설정이 켜져 있고 따르기도 켜 두면, 투명도 줄이기는 유리 대신 불투명한 캡슐을, 대비 증가는 1pt 불투명 테두리를, 동작 줄이기는 페이드 없이 나타나고 사라지는 OSD를 만듭니다.")
        }
    }

    private static func systemState(_ isOn: Bool) -> String {
        "지금 시스템: \(isOn ? "켜짐" : "꺼짐")"
    }

    // MARK: - 막대

    private var barSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionTitle(title: "막대")
                .padding(.top, 12)
            SettingsBox(spacing: 0, padding: 0) {
                SettingsRow(title: "덧입힘 색") {
                    Circle()
                        .fill(Color(editor.osd.boostRGBA))
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                    boostColorMenu
                }
                Divider()
                SettingsRow(title: "메뉴 슬라이더에도 같은 색") {
                    Toggle("메뉴 슬라이더에도 같은 색", isOn: editor.binding(\.menuSliderUsesBoostColor))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
    }

    /// 이름 있는 색 여덟 개, 구분선, "사용자 지정…". 체크는 지금 색에 붙는다.
    /// 드롭다운(`Picker`)이 아니라 `Menu`로 만든 것은, 사용자 지정 색이 이미 골라진 상태에서도 "사용자 지정…"을 다시 눌러 색 패널을 열 수 있게 하려는 것이다.
    private var boostColorMenu: some View {
        let current = OSDColorChoice(hex: editor.osd.boostColor)
        return Menu {
            ForEach(OSDColorChoice.allCases) { choice in
                Toggle(choice.name, isOn: Binding(
                    get: { current == choice },
                    set: { _ in editor.change { $0.boostColor = choice.hex } }
                ))
            }
            Divider()
            Toggle("사용자 지정…", isOn: Binding(
                get: { current == nil },
                set: { _ in openColorPanel() }
            ))
        } label: {
            Text(current?.name ?? "사용자 지정")
        }
        .menuStyle(.button)
        .fixedSize()
        .accessibilityLabel(Text("덧입힘 색"))
    }

    private func openColorPanel() {
        CustomColorPicker.shared.open(current: editor.osd.boostRGBA) { rgba in
            editor.change { $0.boostColor = rgba.hex }
        }
    }

    // MARK: - 표시

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionTitle(title: "표시")
                .padding(.top, 12)
            SettingsBox(spacing: 0, padding: 0) {
                SettingsRow(title: "표시할 화면") {
                    Picker("표시할 화면", selection: editor.binding(\.screen)) {
                        Text("내장 디스플레이").tag(OSDAppearance.Screen.builtIn)
                        Text("메뉴바가 있는 화면").tag(OSDAppearance.Screen.menuBarScreen)
                        Text("마우스가 있는 화면").tag(OSDAppearance.Screen.mouseScreen)
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
                Divider()
                SettingsRow(title: "전체 화면 앱 위에도 보이기") {
                    Toggle("전체 화면 앱 위에도 보이기", isOn: editor.binding(\.showsOverFullScreen))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
    }
}
