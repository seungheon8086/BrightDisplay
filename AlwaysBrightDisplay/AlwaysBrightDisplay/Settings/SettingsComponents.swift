// 출처: MonitorTool/MonitorTool/Settings/SettingsComponents.swift (MonitorTool 커밋 38440ec, 사용자 본인 코드)
// 옮겨 와서 말투와 이름만 이 앱에 맞췄다. `SettingsRow`는 이 앱에서 새로 더한 조각이다.

import SwiftUI

// 설정 창의 탭들이 함께 쓰는 작은 조각

/// 설정 창의 공통 크기
enum SettingsLayout {
    /// 탭 내용의 폭
    static let width: CGFloat = 520
}

/// 설정 창의 소제목 (예: "재질")
struct SettingsSectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
    }
}

/// 소제목 아래 설명 글
struct SettingsNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 둥근 상자 (밝은 화면에서는 흰 바탕, 어두운 화면에서는 어두운 바탕)
struct SettingsBox<Content: View>: View {
    var spacing: CGFloat = 8
    var padding: CGFloat = 12
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }
}

/// 상자 안의 한 줄: 왼쪽에 이름(과 작은 설명), 오른쪽에 컨트롤. (MonitorTool은 줄마다 같은 모양을 직접 적었다)
struct SettingsRow<Trailing: View>: View {
    let title: String
    var caption: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13))
                if let caption {
                    Text(caption)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}
