// 출처: MonitorTool/MonitorTool/Settings/GeneralSettingsView.swift의 `ShortcutRecorder` (MonitorTool 커밋 38440ec, 사용자 본인 코드)
// 바꾼 것: `@Environment` 대신 모델을 `let`으로 받는다. 안내 한 줄은 칸과 따로 떼어 설정 상자의 다음 줄로 둘 수 있게 했다.
// 문구는 `MenuTexts`에서 가져오고, 문제 종류(빨강·주황)에 따라 색을 나눈다.

import AppIntegration
import SwiftUI

/// 설정 창 "긴급 해제 단축키"의 녹화 칸과 "기본값으로" 단추.
/// 칸을 누르면 "새 단축키를 누르세요"로 바뀌고, 다음에 누른 조합이 바로 새 단축키가 된다. (#90)
struct EmergencyHotKeyRecorder: View {
    let model: EmergencyHotKeyModel

    var body: some View {
        HStack(spacing: 10) {
            Button {
                if model.isRecording {
                    model.cancelRecording()
                } else {
                    model.startRecording()
                }
            } label: {
                Text(model.isRecording ? MenuTexts.emergencyHotKeyRecording : model.combo.displayText)
                    .font(.system(size: 13))
                    .foregroundStyle(model.isRecording ? Color.accentColor : Color.primary)
                    .frame(width: 180, height: 26)
                    .background(fieldFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(fieldBorder, lineWidth: model.isRecording ? 2 : 1)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(MenuTexts.emergencyHotKeyAccessibilityLabel))
            .accessibilityValue(Text(model.combo.displayText))
            .accessibilityHint(Text(MenuTexts.emergencyHotKeyAccessibilityHint))

            Button(MenuTexts.emergencyHotKeyReset) {
                model.resetToStandard()
            }
            .controlSize(.small)
        }
    }

    private var fieldFill: Color {
        model.isRecording ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.05)
    }

    private var fieldBorder: Color {
        model.isRecording ? Color.accentColor : Color.primary.opacity(0.15)
    }
}

/// 칸 아래 한 줄. 문제가 있으면 그 글(빨강, 시작 때 대신 등록은 주황), 없고 녹화 중이면 "Esc : 취소"(보조색), 아니면 아무것도 보이지 않는다.
struct EmergencyHotKeyHint: View {
    let model: EmergencyHotKeyModel

    var body: some View {
        if let text = hint {
            Text(text.text)
                .font(.system(size: 11))
                .foregroundStyle(text.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
        }
    }

    private var hint: (text: String, color: Color)? {
        if let problem = model.problem {
            let isReplacement: Bool
            if case .usingDefaultInstead = problem { isReplacement = true } else { isReplacement = false }
            return (MenuTexts.emergencyHotKeyProblem(problem), isReplacement ? Color.orange : Color.red)
        }
        if model.isRecording {
            return (MenuTexts.emergencyHotKeyCancelHint, Color.secondary)
        }
        return nil
    }
}
