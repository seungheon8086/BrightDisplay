// 출처: MonitorTool/MonitorTool/Settings/SettingsWindowController.swift (MonitorTool 커밋 38440ec, 사용자 본인 코드)
// 옮겨 와서 탭을 일반·OSD 모양·OSD 표시·진단 넷으로 하고, 이 앱의 컨트롤러를 받도록 고쳤다.
// 창 높이 맞추기(`SettingsTabViewController`)는 그대로 두고, 화면보다 길면 자르고 스크롤하도록 더했다(#75).

import AppIntegration
import AppKit
import QuartzCore
import SwiftUI

/// 설정 창. 메뉴바 앱이라 SwiftUI의 `Settings` 장면 대신 직접 만든 창을 쓴다.
/// 위쪽 도구 막대의 탭(일반·OSD 모양·OSD 표시·진단)으로 화면을 바꾼다. 창 하나를 만들어 다시 쓰고, 닫아도 앱은 끝나지 않는다.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    /// 설정 창의 탭 (왼쪽부터 차례대로)
    enum Tab: Int {
        case general
        case osdLook
        case osdDisplay
        case diagnostics
    }

    /// 처음 열 때 만든다(static let은 처음 쓸 때 만들어진다).
    static let shared = SettingsWindowController(
        controller: AppModel.shared.controller,
        loginItem: AppModel.shared.loginItem,
        emergencyHotKey: AppModel.shared.emergencyHotKey,
        diagnostics: AppModel.shared.diagnostics
    )

    private let window: NSWindow
    private let tabs: SettingsTabViewController
    /// 탭 내용의 최대 높이. 창이 있는 화면에 맞춰 `updateSizeLimit()`이 정한다.
    private let sizeLimit: SettingsSizeLimit
    private var screenObserver: (any NSObjectProtocol)?
    /// 설정 창을 닫을 때 녹화 중이던 긴급 해제 단축키를 취소하려고 든다.
    private let emergencyHotKey: EmergencyHotKeyModel

    private init(controller: BrightnessController, loginItem: LoginItemModel, emergencyHotKey: EmergencyHotKeyModel, diagnostics: DiagnosticsModel) {
        // super.init 전에는 self의 속성을 읽을 수 없어서, 지역 상수로 먼저 만들고 나중에 넣는다.
        let limit = SettingsSizeLimit()
        let tabs = SettingsTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(SettingsWindowController.tab(title: "일반", symbol: "gearshape", limit: limit,
                                                         content: GeneralSettingsView(controller: controller, loginItem: loginItem, emergencyHotKey: emergencyHotKey)))
        tabs.addTabViewItem(SettingsWindowController.tab(title: "OSD 모양", symbol: "paintpalette", limit: limit,
                                                         content: OSDLookSettingsView(controller: controller)))
        tabs.addTabViewItem(SettingsWindowController.tab(title: "OSD 표시", symbol: "sun.max", limit: limit,
                                                         content: OSDDisplaySettingsView(controller: controller)))
        tabs.addTabViewItem(SettingsWindowController.tab(title: MenuTexts.diagnosticsTabTitle, symbol: "stethoscope", limit: limit,
                                                         content: DiagnosticsSettingsView(diagnostics: diagnostics)))

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false

        self.tabs = tabs
        self.window = window
        self.sizeLimit = limit
        self.emergencyHotKey = emergencyHotKey
        super.init()

        window.delegate = self
        updateSizeLimit()
        tabs.fitWindowToSelectedTab(animated: false)
        window.center()

        // 화면을 바꾸거나(연결·해상도) 창이 다른 화면으로 가면 최대 높이를 다시 정한다.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateSizeLimit() }
        }
    }

    /// 탭 내용의 최대 높이를 창이 있는 화면(없으면 기본 화면)의 `visibleFrame`에 맞춰 정한다.
    /// 값이 바뀌면 탭의 이상 높이가 바뀌고 `SettingsTabViewController`가 창을 맞춘다.
    private func updateSizeLimit() {
        guard let visible = tabs.currentVisibleFrame() else {
            sizeLimit.maxContentHeight = .infinity
            return
        }
        // 제목 막대·도구 막대 높이: 같은 내용 크기로 창 틀을 만들어 뺀다.
        let probe: CGFloat = 100
        let chrome = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: SettingsLayout.width, height: probe)).height - probe
        sizeLimit.maxContentHeight = SettingsWindowSizing.maxContentHeight(visibleHeight: visible.height, chromeHeight: chrome)
    }

    /// 설정 창을 앞으로 가져온다. 메뉴바 앱은 먼저 앱을 활성화해야 창이 다른 앱 뒤에 숨지 않는다.
    /// - Parameter tab: 이 탭을 골라서 보여 준다. (nil이면 마지막에 보던 탭)
    func show(tab: Tab? = nil) {
        if let tab {
            tabs.selectedTabViewItemIndex = tab.rawValue
        }
        // 닫아 둔 사이에 화면이 바뀌었을 수 있다.
        updateSizeLimit()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidChangeScreen(_ notification: Notification) {
        updateSizeLimit()
    }

    /// 설정 창이 키 창에서 물러나면(다른 앱으로 가기, 메뉴 막대 메뉴 열기, 창 밖 클릭) 긴급 해제 단축키 녹화를 취소한다.
    /// MonitorTool에는 없는 동작이다. 녹화 중에는 긴급 키 등록이 풀려 있어서, 칸을 누른 채 떠나면 긴급 키가 없는 상태가 이어진다(P5).
    /// 녹화 중이 아니면 아무 일도 없다.
    func windowDidResignKey(_ notification: Notification) {
        emergencyHotKey.cancelRecording()
    }

    func windowWillClose(_ notification: Notification) {
        // 색 패널이 열려 있으면 함께 닫는다. 닫힌 창의 설정을 계속 바꾸지 않게 한다.
        CustomColorPicker.shared.close()
        // 새 긴급 해제 단축키를 기다리던 중이면 취소하고 원래 단축키를 다시 등록한다. 탭을 바꿀 때는 취소하지 않는다.
        emergencyHotKey.cancelRecording()
    }

    private static func tab<Content: View>(title: String, symbol: String, limit: SettingsSizeLimit, content: Content) -> NSTabViewItem {
        // 내용은 스크롤 영역 안에 둔다. 화면보다 길면 `limit`으로 잘려 스크롤된다.
        let controller = NSHostingController(rootView: SettingsScrollTab(limit: limit) { content })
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

        // 창 크기(막대 포함). 위쪽·왼쪽 끝은 그대로 두고, 화면보다 길면 자르고, 화면 밖으로 빠져나가면 안으로 옮긴다.
        let wanted = window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size
        let frame = SettingsWindowSizing.topAnchoredFrame(current: window.frame, size: wanted, visible: currentVisibleFrame())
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

    /// 창이 있는 화면의 `visibleFrame`(메뉴바·Dock 제외). 창이 아직 화면에 없으면 기본 화면. 화면이 없으면 nil.
    func currentVisibleFrame() -> NSRect? {
        (view.window?.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
    }

    /// 지금 움직이고 있는 창 크기의 목표
    private var targetFrame: NSRect?

    private var selectedController: NSViewController? {
        guard tabViewItems.indices.contains(selectedTabViewItemIndex) else { return nil }
        return tabViewItems[selectedTabViewItemIndex].viewController
    }
}
