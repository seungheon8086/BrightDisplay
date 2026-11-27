import AppIntegration
import AppKit
import SwiftUI

/// `OSDRGBA`(순수 값)와 SwiftUI·AppKit 색 사이의 변환. 순수 쪽(AppIntegration)은 화면 틀을 모른다.
extension Color {
    init(_ rgba: OSDRGBA) {
        self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
    }
}

extension OSDRGBA {
    /// `NSColor`를 sRGB로 바꿔 읽는다. 알파는 1로 둔다(덧입힘은 불투명). 바꿀 수 없는 색이면 nil.
    init?(opaque color: NSColor) {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        self.init(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent, alpha: 1)
    }

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

/// 덧입힘 색의 "사용자 지정…"이 여는 macOS 색 패널(`NSColorPanel`). 앱 전체에서 하나뿐인 공용 패널을 쓴다.
/// 패널에서 색을 고를 때마다(드래그 중에도) 클로저를 부른다. 설정 창이 닫히면 `close()`로 연결을 끊는다.
final class CustomColorPicker: NSObject {
    static let shared = CustomColorPicker()

    private var onChange: ((OSDRGBA) -> Void)?

    func open(current: OSDRGBA, onChange: @escaping (OSDRGBA) -> Void) {
        let panel = NSColorPanel.shared
        panel.showsAlpha = false  // 덧입힘은 불투명이라 알파는 고르지 않는다
        panel.isContinuous = true
        // 색을 먼저 넣고 나중에 연결한다. 우리가 넣은 색이 "사용자가 바꿈"으로 들어오지 않게 한다.
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.color = current.nsColor
        self.onChange = onChange
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard onChange != nil else { return }
        onChange = nil
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.close()
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        guard let rgba = OSDRGBA(opaque: sender.color) else { return }
        onChange?(rgba)
    }
}

/// 시스템의 접근성 표시 설정(투명도 줄이기·대비 증가·동작 줄이기)이 지금 켜져 있는지. 바뀌면 화면이 따라 바뀐다.
@Observable
final class SystemAccessibilityStatus {
    private(set) var reduceTransparency = false
    private(set) var increaseContrast = false
    private(set) var reduceMotion = false

    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    init() {
        refresh()
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    isolated deinit {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    private func refresh() {
        let workspace = NSWorkspace.shared
        reduceTransparency = workspace.accessibilityDisplayShouldReduceTransparency
        increaseContrast = workspace.accessibilityDisplayShouldIncreaseContrast
        reduceMotion = workspace.accessibilityDisplayShouldReduceMotion
    }
}
