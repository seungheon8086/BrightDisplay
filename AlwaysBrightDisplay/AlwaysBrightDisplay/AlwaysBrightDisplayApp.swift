import AppIntegration
import SwiftUI

/// 메뉴바 앱. Dock 아이콘 없이 메뉴바에서만 돈다(FR-5, `INFOPLIST_KEY_LSUIElement`).
/// 연결 로직은 모두 `Packages/AppIntegration`에 있고, 여기는 화면과 시작·종료 연결만 둔다.
@main
struct AlwaysBrightDisplayApp: App {
    /// 앱 종료(`applicationShouldTerminate`)를 받는 델리게이트. SwiftUI 앱은 `NSApplicationDelegate`를 이렇게 붙인다.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    private let controller = AppModel.shared.controller
    private let emergencyHotKey = AppModel.shared.emergencyHotKey
    private let diagnostics = AppModel.shared.diagnostics

    var body: some Scene {
        MenuBarExtra {
            MenuView(controller: controller, emergencyHotKey: emergencyHotKey, diagnostics: diagnostics)
        } label: {
            MenuBarIcon(controller: controller)
        }
        .menuBarExtraStyle(.window)
    }
}
