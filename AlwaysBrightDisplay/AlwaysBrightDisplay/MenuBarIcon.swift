import AppIntegration
import SwiftUI

/// 메뉴바 아이콘. 부스트 중이면 채워지고, HDR 때문에 물러났거나 알림이 온 뒤 3초 동안은 바뀐다. (FR-6, Q15)
///
/// 우선순위: 알림 깜빡임 > 부스트 중 > HDR로 물러남 > 부스트 밖 HDR(#84) > 기본
struct MenuBarIcon: View {
    let controller: BrightnessController

    /// 부스트 중 HDR 때문에 물러났다 (FR-6)
    static let yieldedSymbol = "sun.max.trianglebadge.exclamationmark"
    /// 부스트하지 않는 동안 HDR 화면이 보인다 (설정 "HDR 표시: 항상", #84). 화면 확인 뒤 고르기 쉽게 이름을 한 곳에 둔다.
    /// 후보(모두 이 Mac의 SF Symbols에 있음): `sun.max.circle`(첫째), `sun.dust`, `sparkles`. 이유는 PR 설명과 notes에 있다.
    static let hdrVisibleSymbol = "sun.max.circle"

    var body: some View {
        Image(systemName: symbolName)
            .accessibilityLabel("AlwaysBrightDisplay")
    }

    private var symbolName: String {
        if controller.isNoticeFlashing { return "exclamationmark.triangle" }
        switch controller.engineStatus {
        case .boosting: return "sun.max.fill"
        case .yieldedToHDR: return Self.yieldedSymbol
        case .checking, .ready, .unavailable: return controller.hdrVisibleOutsideBoost ? Self.hdrVisibleSymbol : "sun.max"
        }
    }
}
