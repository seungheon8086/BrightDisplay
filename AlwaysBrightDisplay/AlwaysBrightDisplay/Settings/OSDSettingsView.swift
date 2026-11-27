// 구성과 문구는 MonitorTool/MonitorTool/Settings/PanelSettingsView.swift의 `PanelBackgroundRow`와
// AppearanceSettingsView.swift의 `ItemColorRow`(MonitorTool 커밋 38440ec, 사용자 본인 코드)를 따라 이 앱의 OSD 항목으로 다시 썼다.
// 배경 흐림 행도 같은 모양이다(2026-11-27 #73). 흐림을 거는 비공개 호출은 SystemBridge의 `LiquidGlassPanel`에 있고, 여기는 값만 바꾼다.

import AppIntegration
import SwiftUI

/// 설정 창 "OSD" 탭: 재질·접근성·막대 색·표시 위치. (#63 C2, 항목과 기본값은 설계안 표대로)
///
/// 값을 바꾸면 곧바로 컨트롤러에 넘기고(`setOSDAppearance`) 진짜 자리에 OSD를 띄워 보인다(`previewOSD`).
/// 슬라이더는 끄는 동안에도 계속 반영한다. 저장은 컨트롤러가 0.3초 모아서 한다.
struct OSDSettingsView: View {
    let controller: BrightnessController

    @State private var system = SystemAccessibilityStatus()

    private var osd: OSDAppearance { controller.settings.osd }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            materialSection
            accessibilitySection
            barSection
            displaySection
            bottomButtons
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 24, trailing: 24))
        .frame(width: SettingsLayout.width, alignment: .leading)
    }

    // MARK: - 값 잇기

    /// `@Observable` 컨트롤러의 값을 SwiftUI 컨트롤이 읽고 쓰게 잇는다.
    /// 읽을 때는 `controller.settings.osd`를 읽으므로(관찰됨) 값이 바뀌면 화면이 다시 그려진다.
    /// 쓸 때는 설정 전체를 복사해 한 칸만 고친 뒤 `setOSDAppearance`로 넘기고 OSD를 미리 보인다.
    private func binding<Value>(_ keyPath: WritableKeyPath<OSDAppearance, Value> & Sendable) -> Binding<Value> {
        Binding(
            get: { controller.settings.osd[keyPath: keyPath] },
            set: { newValue in change { $0[keyPath: keyPath] = newValue } }
        )
    }

    private func change(_ edit: (inout OSDAppearance) -> Void) {
        var updated = controller.settings.osd
        edit(&updated)
        controller.setOSDAppearance(updated)
        controller.previewOSD()
    }

    // MARK: - 재질

    private var materialSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionTitle(title: "재질")
            SettingsBox(spacing: 0, padding: 0) {
                SettingsRow(title: "유리") {
                    Picker("유리", selection: binding(\.glass)) {
                        Text("투명").tag(OSDAppearance.Glass.clear)
                        Text("기본").tag(OSDAppearance.Glass.regular)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 160)
                }
                Divider()
                SettingsRow(title: "색조") {
                    Text("어둡게").font(.system(size: 11)).foregroundStyle(.secondary)
                    Slider(value: binding(\.tint), in: OSDAppearance.tintRange)
                        .frame(width: 180)
                        .accessibilityLabel(Text("OSD 유리 색조"))
                    Text("밝게").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Divider()
                SettingsRow(title: "배경 흐림") {
                    Text("없음").font(.system(size: 11)).foregroundStyle(.secondary)
                    Slider(value: binding(\.blur), in: OSDAppearance.blurRange)
                        .frame(width: 180)
                        .disabled(!BrightnessOSD.isBackgroundBlurAvailable)
                        .accessibilityLabel(Text("OSD 뒤 배경 흐림"))
                    Text("강하게").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Divider()
                SettingsRow(title: "밝음·어두움") {
                    Picker("밝음·어두움", selection: binding(\.appearance)) {
                        Text("어두움").tag(OSDAppearance.Scheme.dark)
                        Text("밝음").tag(OSDAppearance.Scheme.light)
                        Text("시스템").tag(OSDAppearance.Scheme.system)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 200)
                }
                Divider()
                SettingsRow(title: "테두리") {
                    Toggle("테두리", isOn: binding(\.rim.on))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                // 테두리가 꺼져 있으면 아래 네 줄은 흐리게 두고 건드릴 수 없다.
                Group {
                    Divider()
                    SettingsSliderRow(
                        title: "테두리 두께", value: binding(\.rim.width), range: OSDAppearance.Rim.widthRange,
                        valueText: String(format: "%.2fpt", osd.rim.width)
                    )
                    Divider()
                    SettingsSliderRow(
                        title: "위쪽 밝기", value: binding(\.rim.top), range: OSDAppearance.Rim.alphaRange,
                        valueText: Self.percent(osd.rim.top)
                    )
                    Divider()
                    SettingsSliderRow(
                        title: "아래쪽 밝기", value: binding(\.rim.bottom), range: OSDAppearance.Rim.alphaRange,
                        valueText: Self.percent(osd.rim.bottom)
                    )
                    Divider()
                    SettingsSliderRow(
                        title: "방향", value: binding(\.rim.angle), range: OSDAppearance.Rim.angleRange,
                        valueText: "\(Int(osd.rim.angle.rounded()))°"
                    )
                }
                .disabled(!osd.rim.on)
                .opacity(osd.rim.on ? 1 : 0.45)
                Divider()
                HStack {
                    Spacer(minLength: 0)
                    Button("기본으로") {
                        change { $0.resetMaterial() }
                    }
                    .disabled(osd.materialIsDefault)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - 접근성

    private var accessibilitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionTitle(title: "접근성")
                .padding(.top, 12)
            SettingsBox(spacing: 0, padding: 0) {
                SettingsRow(title: "투명도 줄이기 따르기", caption: Self.systemState(system.reduceTransparency)) {
                    Toggle("투명도 줄이기 따르기", isOn: binding(\.followsReduceTransparency))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Divider()
                SettingsRow(title: "대비 증가 따르기", caption: Self.systemState(system.increaseContrast)) {
                    Toggle("대비 증가 따르기", isOn: binding(\.followsIncreaseContrast))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Divider()
                SettingsRow(title: "동작 줄이기 따르기", caption: Self.systemState(system.reduceMotion)) {
                    Toggle("동작 줄이기 따르기", isOn: binding(\.followsReduceMotion))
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
                        .fill(Color(osd.boostRGBA))
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                    boostColorMenu
                }
                Divider()
                SettingsRow(title: "메뉴 슬라이더에도 같은 색") {
                    Toggle("메뉴 슬라이더에도 같은 색", isOn: binding(\.menuSliderUsesBoostColor))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
    }

    /// 이름 있는 색 여덟 개, 구분선, "사용자 지정…". 체크는 지금 색에 붙는다.
    /// 드롭다운(`Picker`)이 아니라 `Menu`로 만든 것은, 사용자 지정 색이 이미 골라진 상태에서도 "사용자 지정…"을 다시 눌러 색 패널을 열 수 있게 하려는 것이다.
    private var boostColorMenu: some View {
        let current = OSDColorChoice(hex: osd.boostColor)
        return Menu {
            ForEach(OSDColorChoice.allCases) { choice in
                Toggle(choice.name, isOn: Binding(
                    get: { current == choice },
                    set: { _ in change { $0.boostColor = choice.hex } }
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
        CustomColorPicker.shared.open(current: osd.boostRGBA) { rgba in
            change { $0.boostColor = rgba.hex }
        }
    }

    // MARK: - 표시

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionTitle(title: "표시")
                .padding(.top, 12)
            SettingsBox(spacing: 0, padding: 0) {
                SettingsRow(title: "표시할 화면") {
                    Picker("표시할 화면", selection: binding(\.screen)) {
                        Text("내장 디스플레이").tag(OSDAppearance.Screen.builtIn)
                        Text("메뉴바가 있는 화면").tag(OSDAppearance.Screen.menuBarScreen)
                        Text("마우스가 있는 화면").tag(OSDAppearance.Screen.mouseScreen)
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
                Divider()
                SettingsRow(title: "전체 화면 앱 위에도 보이기") {
                    Toggle("전체 화면 앱 위에도 보이기", isOn: binding(\.showsOverFullScreen))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
    }

    // MARK: - 맨 아래

    private var bottomButtons: some View {
        HStack(alignment: .center, spacing: 12) {
            Spacer(minLength: 0)
            Button("모두 기본으로") {
                change { $0 = OSDAppearance() }
            }
            .disabled(osd == OSDAppearance())
            Button("OSD 미리 보기") {
                controller.previewOSD()
            }
        }
        .padding(.top, 8)
    }

    private static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}

/// 슬라이더 한 줄: 이름 · 슬라이더 · 지금 값
private struct SettingsSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let valueText: String

    var body: some View {
        SettingsRow(title: title) {
            Slider(value: $value, in: range)
                .frame(width: 180)
                .accessibilityLabel(Text(title))
            Text(valueText)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
    }
}
