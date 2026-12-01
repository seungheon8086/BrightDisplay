import AppKit
import Darwin
import QuartzCore
import Synchronization

// ─────────────────────────────────────────────────────────────────────────────────────────────
// LiquidGlassPanel: 활성 앱이 아니어도 Liquid Glass를 활성일 때의 모습으로 그리는 창 (#73)
//
// 왜: Liquid Glass는 창이 활성 모습이 아니면 뿌옇고 납작하게 그려진다. 앱 OSD는 키 창이 되지 않고 메뉴바 앱도 활성이
//     아니라서 늘 비활성 모습이었다. 아래 세 가지로 이를 바로잡는다 (P3: 비공개 API는 SystemBridge 안에서만).
//
// 쓰는 것 (각각 docs/research/private-apis.md에 기록):
//  1. AppKit 비공개 메서드 덮어쓰기: `_hasActiveAppearance`, `_hasActiveAppearanceIgnoringKeyFocus`, `_hasKeyAppearance`,
//     `_hasMainAppearance`. 늘 true를 돌려 "늘 활성 모습"으로 그리게 한다. 키 입력·포커스의 실제 상태는 바꾸지 않는다.
//  2. `_cornerMask`: 창 서버가 창 뒤 흐림과 그림자를 만들 때 쓰는 모양 그림. 없으면 창 전체 사각형이 흐려져서
//     둥근 유리 바깥 네 귀퉁이에 네모가 보인다.
//  3. `CGSMainConnectionID`, `CGSSetWindowBackgroundBlurRadius`: `dlsym(RTLD_DEFAULT)`로 찾아 창 뒤 흐림 반지름을 정한다.
//
// 출처: 사용자 본인의 앱 MonitorTool(커밋 5677ab7)의 `SidePanel.swift`·`PanelController.swift`·`WindowBlur.swift`와 같은
//       방법이다. 다른 앱의 코드는 보지 않았다.
//
// 안전: 심볼을 못 찾거나 호출이 실패해도 죽지 않고 해당 기능만 꺼진다(흐림 없음, 모양 그림 없음).
// ─────────────────────────────────────────────────────────────────────────────────────────────

/// 늘 활성 모습으로 그리고, 둥근 모양 그림과 창 뒤 흐림을 쓸 수 있는 `NSPanel`.
///
/// `@objc` 메서드는 Objective-C 런타임이 이름(셀렉터)으로 찾아 부른다. AppKit이 `_hasActiveAppearance`를 부르면
/// 부모(NSWindow)의 구현 대신 이 클래스의 것이 먼저 걸린다. Swift가 컴파일 때 아는 선언이 아니므로 `override`는 쓰지 않는다.
/// 이 메서드들은 창 서버나 다른 스레드에서 불릴 수 있어서 `nonisolated`로 두고, 바뀌는 상태는 `Mutex`로 지킨다.
open class LiquidGlassPanel: NSPanel {
    /// Mutex 안에 NSImage를 직접 두면 Sendable 검사에 걸려서 상자에 담는다. NSImage는 만든 뒤 읽기만 하면 스레드 안전하다.
    private final class MaskBox: @unchecked Sendable {
        let radius: Double
        let image: NSImage
        init(radius: Double, image: NSImage) {
            self.radius = radius
            self.image = image
        }
    }

    private let mask = Mutex<MaskBox?>(nil)

    // MARK: 진단이 확인하는 이름

    /// 아래에서 덮어쓰는 "늘 활성 모습" 메서드 넷의 셀렉터 이름. `#selector`로 만들어서 덮어쓰는 메서드와 이름이 어긋날 수 없다.
    /// 진단(`PrivateAPIDiagnostics`)이 `NSPanel`에 이 이름의 메서드가 아직 있는지 본다.
    nonisolated static let appearanceSelectorNames: [String] = [
        NSStringFromSelector(#selector(LiquidGlassPanel._hasActiveAppearance)),
        NSStringFromSelector(#selector(LiquidGlassPanel._hasActiveAppearanceIgnoringKeyFocus)),
        NSStringFromSelector(#selector(LiquidGlassPanel._hasKeyAppearance)),
        NSStringFromSelector(#selector(LiquidGlassPanel._hasMainAppearance)),
    ]

    /// 둥근 모양 그림 메서드의 셀렉터 이름. 위와 같은 방법으로 만든다.
    nonisolated static let cornerMaskSelectorName = NSStringFromSelector(#selector(LiquidGlassPanel._cornerMask))

    // MARK: 덮어쓴 AppKit 비공개 메서드 (늘 활성 모습)

    @objc nonisolated func _hasActiveAppearance() -> Bool { true }
    @objc nonisolated func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    @objc nonisolated func _hasKeyAppearance() -> Bool { true }
    @objc nonisolated func _hasMainAppearance() -> Bool { true }

    // MARK: 덮어쓴 AppKit 비공개 메서드 (둥근 모양 그림)

    /// `setCornerRadius(_:)`로 만든 그림. 아직 정하지 않았으면 nil(모양 그림 없음, 창 전체 사각형).
    @objc nonisolated func _cornerMask() -> NSImage? {
        mask.withLock { $0?.image }
    }

    /// 창 서버가 흐림·그림자를 만들 때 쓸 모서리 반지름(pt). 캡슐이면 높이의 절반이다.
    /// 0 이하이거나 숫자가 아니면 모양 그림을 없앤다. 같은 값이면 그림을 다시 만들지 않는다.
    /// 그림은 늘어나는 비트맵이라 창 크기가 바뀌어도 다시 만들 필요가 없다.
    public final func setCornerRadius(_ radius: Double) {
        guard radius.isFinite, radius > 0 else {
            clearCornerMask()
            return
        }
        if mask.withLock({ $0?.radius }) == radius { return }
        guard let image = Self.makeCornerMaskImage(radius: radius) else {
            clearCornerMask()
            return
        }
        mask.withLock { $0 = MaskBox(radius: radius, image: image) }
        invalidateShadow()
    }

    private func clearCornerMask() {
        guard mask.withLock({ let had = $0 != nil; $0 = nil; return had }) else { return }
        invalidateShadow()
    }

    /// 지금 정한 모서리 반지름. 없으면 nil. (테스트와 확인용)
    public final var cornerRadius: Double? { mask.withLock { $0?.radius } }

    /// 현재 모양 그림. 없으면 nil. (테스트와 확인용)
    public final var cornerMaskImage: NSImage? { mask.withLock { $0?.image } }

    /// 모서리 부분만 그대로 두고 가운데를 늘리는 `capInsets`를 단 그림을 만든다.
    /// 부드러운(continuous) 모서리로 칠한다. 캡슐은 모서리 반지름이 변의 절반이므로 `capInset`을 반지름과 같게 하면
    /// 높이 `2r`짜리 창에서도 위아래 모서리가 서로 겹치지 않는다(반지름이 더 큰 모서리는 `1.6배`까지 여유를 둔다).
    /// 창 서버가 다른 스레드에서 그릴 수도 있어서 그리는 함수를 넘기지 않고 미리 비트맵으로 만들어 둔다.
    nonisolated static func makeCornerMaskImage(radius: Double) -> NSImage? {
        let inset = Self.capInset(forRadius: radius)
        let side = inset * 2 + 1
        let scale = 2.0
        let pixels = Int((side * scale).rounded())
        guard pixels > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        // CALayer로 부드러운 모서리를 그린다(SwiftUI 없이도 같은 곡선이다). 레이어는 이 함수 안에서만 쓴다.
        let layer = CALayer()
        layer.frame = CGRect(x: 0, y: 0, width: side, height: side)
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        layer.cornerRadius = CGFloat(radius)
        layer.cornerCurve = .continuous
        context.scaleBy(x: scale, y: scale)
        layer.render(in: context)

        guard let bitmap = context.makeImage() else { return nil }
        let image = NSImage(cgImage: bitmap, size: NSSize(width: side, height: side))
        image.capInsets = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        image.resizingMode = .stretch
        return image
    }

    /// 늘어나는 그림의 모서리 크기(pt). 반지름 이상이어야 곡선이 다 들어가고, 정수로 맞춘다.
    nonisolated static func capInset(forRadius radius: Double) -> Double {
        ceil(radius)
    }

    // MARK: 창 뒤 흐림

    /// 이 Mac에서 창 뒤 흐림을 쓸 수 있는지(두 함수를 모두 찾았는지)
    public static var isBackgroundBlurAvailable: Bool { WindowBlur.isAvailable }

    /// 창 뒤 흐림 반지름을 정한다(0이면 끔). 성공하면 true.
    /// 창이 화면에 올라와 창 번호가 생긴 뒤(`windowNumber > 0`)에만 된다. 아니면 false를 돌려주고 아무것도 하지 않는다.
    /// 함수를 못 찾거나 실패해도 false이고, 흐림 없이 그대로 계속한다. 창을 보일 때마다 다시 걸어야 한다.
    @discardableResult
    public final func setBackgroundBlur(radius: Int) -> Bool {
        WindowBlur.apply(radius: radius, windowNumber: windowNumber)
    }
}

/// 창 뒤 배경 흐림. 흐림 세기를 정하는 공개 기능이 없어서 비공개 CoreGraphics 함수를 `dlsym`으로 찾아 부른다.
enum WindowBlur {
    private typealias MainConnectionFunction = @convention(c) () -> Int32
    private typealias SetBlurRadiusFunction = @convention(c) (Int32, Int32, Int32) -> Int32

    /// 이 Mac에서 쓸 수 있는지(두 함수를 모두 찾았는지)
    static var isAvailable: Bool { mainConnection != nil && setBlurRadius != nil }

    /// 성공하면 true. 함수가 없거나 창 번호가 없거나 오류 코드가 돌아오면 false.
    static func apply(radius: Int, windowNumber: Int) -> Bool {
        guard let mainConnection, let setBlurRadius, windowNumber > 0 else { return false }
        let code = setBlurRadius(mainConnection(), Int32(clamping: windowNumber), Int32(clamping: max(radius, 0)))
        return code == 0
    }

    /// 진단(`PrivateAPIDiagnostics`)도 이 이름으로 심볼을 찾는다.
    static let mainConnectionName = "CGSMainConnectionID"
    static let setBlurRadiusName = "CGSSetWindowBackgroundBlurRadius"

    private static let mainConnection: MainConnectionFunction? = symbol(mainConnectionName)
    private static let setBlurRadius: SetBlurRadiusFunction? = symbol(setBlurRadiusName)

    /// RTLD_DEFAULT(= -2): 이미 불러온 모든 라이브러리(CoreGraphics 포함)에서 찾는다.
    private static func symbol<Function>(_ name: String) -> Function? {
        guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(pointer, to: Function.self)
    }
}
