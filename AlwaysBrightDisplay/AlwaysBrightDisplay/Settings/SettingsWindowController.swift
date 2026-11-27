// 출처: MonitorTool/MonitorTool/Settings/SettingsWindowController.swift (MonitorTool 커밋 38440ec, 사용자 본인 코드)
// 옮겨 와서 탭을 일반·OSD 둘로 줄이고, 이 앱의 컨트롤러를 받도록 고쳤다. 창 높이 맞추기(`SettingsTabViewController`)는 그대로다.

import AppIntegration
import AppKit
import QuartzCore
import SwiftUI

/// 설정 창. 메뉴바 앱이라 SwiftUI의 `Settings` 장면 대신 직접 만든 창을 쓴다.
/// 위쪽 도구 막대의 탭(일반·OSD)으로 화면을 바꾼다. 창 하나를 만들어 다시 쓰고, 닫아도 앱은 끝나지 않는다.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    /// 설정 창의 탭 (왼쪽부터 차례대로)
    enum Tab: Int {
        case general
        case osd
    }

    /// 처음 열 때 만든다(static let은 처음 쓸 때 만들어진다).
    static let shared = SettingsWindowController(controller: AppModel.shared.controller)

    private let window: NSWindow
    private let tabs: SettingsTabViewController

    private init(controller: BrightnessController) {
        // super.init 전에는 self의 속성을 읽을 수 없어서, 지역 상수로 먼저 만들고 나중에 넣는다.
        let tabs = SettingsTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(SettingsWindowController.tab(title: "일반", symbol: "gearshape",
                                                         content: GeneralSettingsView(controller: controller)))
        tabs.addTabViewItem(SettingsWindowController.tab(title: "OSD", symbol: "sun.max",
                                                         content: OSDSettingsView(controller: controller)))

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false

        self.tabs = tabs
        self.window = window
        super.init()

        window.delegate = self
        tabs.fitWindowToSelectedTab(animated: false)
        window.center()
    }

    /// 설정 창을 앞으로 가져온다. 메뉴바 앱은 먼저 앱을 활성화해야 창이 다른 앱 뒤에 숨지 않는다.
    /// - Parameter tab: 이 탭을 골라서 보여 준다. (nil이면 마지막에 보던 탭)
    func show(tab: Tab? = nil) {
        if let tab {
            tabs.selectedTabViewItemIndex = tab.rawValue
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // 색 패널이 열려 있으면 함께 닫는다. 닫힌 창의 설정을 계속 바꾸지 않게 한다.
        CustomColorPicker.shared.close()
    }

    private static func tab<Content: View>(title: String, symbol: String, content: Content) -> NSTabViewItem {
        let controller = NSHostingController(rootView: content)
        controller.sizingOptions = [.preferredContentSize]
        controller.title = title
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }
}

/// 탭을 바꾸거나 내용 높이가 바뀌면 창 크기를 그 탭에 맞춘다. 창 위쪽 끝은 그대로 둔다.
/// 창이 보이는 동안에는 늘었다 줄어드는 애니메이션을 넣는다. 시간은 macOS가 그 크기 변화에 쓰는 기본 시간
/// (`animationResizeTime`, 바뀌는 높이에 비례)을 그대로 쓴다.
/// `setFrame(_:display:animate:)`는 SwiftUI 배치 도중에 불리면 애니메이션이 보이지 않아서 animator로 움직인다.
private final class SettingsTabViewController: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        fitWindowToSelectedTab(animated: true)
    }

    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        super.preferredContentSizeDidChange(for: viewController)
        if viewController === selectedController {
            fitWindowToSelectedTab(animated: true)
        }
    }

    func fitWindowToSelectedTab(animated: Bool) {
        guard let controller = selectedController, let window = view.window else { return }
        var size = controller.preferredContentSize
        if size.width <= 0 || size.height <= 0 {
            size = controller.view.fittingSize
        }
        guard size.width > 0, size.height > 0 else { return }

        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        guard frame != targetFrame ?? window.frame else { return }
        guard animated && window.isVisible else {
            targetFrame = nil
            window.setFrame(frame, display: true)
            return
        }
        // 같은 크기로 가는 중이면 다시 시작하지 않는다. (탭을 고를 때 두 번 불릴 수 있다)
        targetFrame = frame
        NSAnimationContext.runAnimationGroup { context in
            context.duration = window.animationResizeTime(frame)
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if self?.targetFrame == frame {
                    self?.targetFrame = nil
                }
            }
        }
    }

    /// 지금 움직이고 있는 창 크기의 목표
    private var targetFrame: NSRect?

    private var selectedController: NSViewController? {
        guard tabViewItems.indices.contains(selectedTabViewItemIndex) else { return nil }
        return tabViewItems[selectedTabViewItemIndex].viewController
    }
}
