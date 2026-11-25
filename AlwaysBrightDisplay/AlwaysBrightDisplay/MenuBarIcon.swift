import AppIntegration
import SwiftUI

/// 메뉴바 아이콘. 부스트 중이면 채워지고, HDR 때문에 물러났거나 알림이 온 뒤 3초 동안은 바뀐다. (FR-6, Q15)
struct MenuBarIcon: View {
    let controller: BrightnessController

    var body: some View {
        Image(systemName: symbolName)
            .accessibilityLabel("AlwaysBrightDisplay")
    }

    private var symbolName: String {
        if controller.isNoticeFlashing { return "exclamationmark.triangle" }
        switch controller.engineStatus {
        case .boosting: return "sun.max.fill"
        case .yieldedToHDR: return "sun.max.trianglebadge.exclamationmark"
        case .checking, .ready, .unavailable: return "sun.max"
        }
    }
}
