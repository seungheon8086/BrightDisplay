// 구성과 문구는 MonitorTool/MonitorTool/Settings/PanelSettingsView.swift의 `PanelBackgroundRow`
// (MonitorTool 커밋 38440ec, 사용자 본인 코드)를 따라 이 앱의 OSD 항목으로 다시 썼다.
// 배경 흐림 행도 같은 모양이다(2026-11-27 #73). 흐림을 거는 비공개 호출은 SystemBridge의 `LiquidGlassPanel`에 있고, 여기는 값만 바꾼다.

import AppIntegration
import SwiftUI

/// 설정 창 "OSD 모양" 탭: 재질과 캡슐 크기. 진짜 macOS OSD와 나란히 놓고 맞춰 보는 항목들이다. (#63 C2, #75)
/// 값 잇기와 미리 보기는 `OSDSettingsEditor`가 한다. "이 탭 기본으로"는 이 탭의 항목(재질·크기)만 되돌린다.
struct OSDLookSettingsView: View {
    let editor: OSDSettingsEditor

    init(controller: BrightnessController) {
        editor = OSDSettingsEditor(controller: controller)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            materialSection
            sizeSection
            OSDSettingsFooter(editor: editor, isDefault: editor.osd.lookIsDefault) { $0.resetLook() }
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 24, trailing: 24))
        .frame(width: SettingsLayout.width, alignment: .leading)
    }

    // MARK: - 재질

    private var materialSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionTitle(title: "재질")
            SettingsBox(spacing: 0, padding: 0) {
                SettingsRow(title: "유리") {
                    Picker("유리", selection: editor.binding(\.glass)) {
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
                    Slider(value: editor.binding(\.tint), in: OSDAppearance.tintRange)
                        .frame(width: 180)
                        .accessibilityLabel(Text("OSD 유리 색조"))
                    Text("밝게").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Divider()
                SettingsRow(title: "배경 흐림") {
                    Text("없음").font(.system(size: 11)).foregroundStyle(.secondary)
                    Slider(value: editor.binding(\.blur), in: OSDAppearance.blurRange)
                        .frame(width: 180)
                        .disabled(!BrightnessOSD.isBackgroundBlurAvailable)
                        .accessibilityLabel(Text("OSD 뒤 배경 흐림"))
                    Text("강하게").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Divider()
                SettingsRow(title: "밝음·어두움") {
                    Picker("밝음·어두움", selection: editor.binding(\.appearance)) {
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
                    Toggle("테두리", isOn: editor.binding(\.rim.on))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                // 테두리가 꺼져 있으면 아래 네 줄은 흐리게 두고 건드릴 수 없다.
                Group {
                    Divider()
                    SettingsSliderRow(
                        title: "테두리 두께", value: editor.binding(\.rim.width), range: OSDAppearance.Rim.widthRange,
                        valueText: String(format: "%.2fpt", editor.osd.rim.width)
                    )
                    Divider()
                    SettingsSliderRow(
                        title: "위쪽 밝기", value: editor.binding(\.rim.top), range: OSDAppearance.Rim.alphaRange,
                        valueText: Self.percent(editor.osd.rim.top)
                    )
                    Divider()
                    SettingsSliderRow(
                        title: "아래쪽 밝기", value: editor.binding(\.rim.bottom), range: OSDAppearance.Rim.alphaRange,
                        valueText: Self.percent(editor.osd.rim.bottom)
                    )
                    Divider()
                    SettingsSliderRow(
                        title: "방향", value: editor.binding(\.rim.angle), range: OSDAppearance.Rim.angleRange,
                        valueText: "\(Int(editor.osd.rim.angle.rounded()))°"
                    )
                }
                .disabled(!editor.osd.rim.on)
                .opacity(editor.osd.rim.on ? 1 : 0.45)
                Divider()
                HStack {
                    Spacer(minLength: 0)
                    Button("기본으로") {
                        editor.change { $0.resetMaterial() }
                    }
                    .disabled(editor.osd.materialIsDefault)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - 크기 (#75)

    /// 캡슐 너비·높이. 진짜 macOS OSD와 나란히 놓고 맞춰 보는 항목이라 0.5pt 단위로 정한다.
    /// 슬라이더는 눈금이 많아지지 않게 연속으로 두고, 값을 쓸 때 0.5pt 단위로 맞춘다.
    private var sizeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSectionTitle(title: "크기")
                .padding(.top, 12)
            SettingsBox(spacing: 0, padding: 0) {
                SizeRow(title: "너비", value: editor.sizeBinding(\.capsuleWidth), range: OSDAppearance.capsuleWidthRange)
                Divider()
                SizeRow(title: "높이", value: editor.sizeBinding(\.capsuleHeight), range: OSDAppearance.capsuleHeightRange)
                Divider()
                HStack {
                    Spacer(minLength: 0)
                    Button("기본 크기로") {
                        editor.change { $0.resetCapsuleSize() }
                    }
                    .disabled(editor.osd.capsuleSizeIsDefault)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            SettingsNote(text: "진짜 macOS OSD와 나란히 놓고 맞춰 보세요. 막대 길이는 너비를 따라 바뀌고, 모서리는 늘 높이의 절반입니다. 아이콘 크기는 그대로입니다.")
        }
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

/// 크기 한 줄: 이름 · 슬라이더 · 지금 값(pt, 소수 한 자리) · Stepper(0.5pt씩)
private struct SizeRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        SettingsRow(title: title) {
            Slider(value: $value, in: range)
                .frame(width: 180)
                .accessibilityLabel(Text("OSD 캡슐 \(title)"))
            Text(String(format: "%.1fpt", value))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
            Stepper(value: $value, in: range, step: 0.5) {
                Text("OSD 캡슐 \(title) 미세 조정")
            }
            .labelsHidden()
        }
    }
}
