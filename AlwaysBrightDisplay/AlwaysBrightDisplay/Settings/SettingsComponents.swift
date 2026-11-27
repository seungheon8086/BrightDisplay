// 출처: MonitorTool/MonitorTool/Settings/SettingsComponents.swift (MonitorTool 커밋 38440ec, 사용자 본인 코드)
// 옮겨 와서 말투와 이름만 이 앱에 맞췄다. `SettingsRow`는 이 앱에서 새로 더한 조각이다.

import Observation
import SwiftUI

// 설정 창의 탭들이 함께 쓰는 작은 조각

/// 설정 창의 공통 크기
enum SettingsLayout {
    /// 탭 내용의 폭
    static let width: CGFloat = 520
}

/// 탭 내용이 가질 수 있는 가장 큰 높이. 설정 창이 창이 있는 화면에 맞춰 정하고, 탭들이 함께 읽는다. (#75)
/// 값이 바뀌면 탭의 이상 높이가 바뀌고, 창이 그 높이를 따라간다.
@MainActor
@Observable
final class SettingsSizeLimit {
    /// 화면을 모르는 동안은 제한이 없다.
    var maxContentHeight: CGFloat = .infinity
}

/// 설정 창 탭 하나의 겉틀: 내용을 세로 스크롤 영역에 넣는다. (#75)
/// 내용이 화면보다 길면 높이가 `maxContentHeight`로 잘려 스크롤되고, 짧으면 내용 높이 그대로라 스크롤 막대가 안 보이며 튕기지도 않는다.
/// `ScrollView`의 이상 높이는 `min(내용 높이, maxContentHeight)`가 되고, 탭 컨트롤러가 창 높이를 그 값에 맞춘다.
struct SettingsScrollTab<Content: View>: View {
    let limit: SettingsSizeLimit
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.vertical) {
            content
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: limit.maxContentHeight)
    }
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
