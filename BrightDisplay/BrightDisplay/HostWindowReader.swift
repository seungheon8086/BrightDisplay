import AppKit
import SwiftUI

/// 이 뷰가 들어 있는 `NSWindow`를 알려 준다. 배경에 붙여 쓴다: `.background(HostWindowReader { window = $0 })`
///
/// SwiftUI 뷰는 자기 창을 직접 모른다. 투명한 `NSView` 하나를 뷰 계층에 넣고, 그 뷰가 창에 붙을 때(`viewDidMoveToWindow`) 창을 넘겨받는다.
struct HostWindowReader: NSViewRepresentable {
    let onChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        Reader(onChange: onChange)
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Reader: NSView {
        let onChange: (NSWindow?) -> Void

        init(onChange: @escaping (NSWindow?) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("코드로만 만든다") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // 뷰를 그리는 도중에 상태를 바꾸지 않도록 다음 차례에 넘긴다.
            Task { @MainActor [weak self] in
                guard let self else { return }
                onChange(window)
            }
        }
    }
}
