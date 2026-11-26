import AppKit
import Darwin
import Synchronization

// ─────────────────────────────────────────────────────────────────────────────────────────────
// PrivateWindowTricks: osd-lab에서 비공개 API를 쓰는 곳은 이 파일 하나뿐이다 (#63 2차, CLAUDE.md "비공개 API").
//
// 왜: Liquid Glass는 창이 활성이 아니면 뿌옇고 납작하게 그려진다. 진짜 OSD 패널은 일부러 활성화되지 않는 창이라서,
//     같은 방식(nonactivating 패널)으로 만든 앱 OSD가 유리 느낌이 나지 않았다. 아래 셋으로 이 차이를 시험한다.
//
// 쓰는 것 (각각 docs/research/private-apis.md에 기록):
//  1. AppKit 비공개 메서드 덮어쓰기: `_hasActiveAppearance`, `_hasActiveAppearanceIgnoringKeyFocus`, `_hasKeyAppearance`,
//     `_hasMainAppearance`. 늘 true를 돌려 "늘 활성 모습"으로 그리게 한다. 키 입력·포커스의 실제 상태는 바꾸지 않는다.
//  2. `_cornerMask`: 창 서버가 창 뒤 흐림과 그림자를 만들 때 쓰는 모양 그림. 캡슐 모양 그림을 돌려준다.
//  3. `CGSMainConnectionID`, `CGSSetWindowBackgroundBlurRadius`: `dlsym(RTLD_DEFAULT)`로 찾아 창 뒤 흐림 반지름을 정한다.
//
// 출처: 사용자 본인의 이전 프로젝트 MonitorTool(커밋 5677ab7)의 `SidePanel.swift`·`WindowBlur.swift`와 같은 방법이다.
//       그 코드의 주석이 밝힌 대로 Chromium·Electron, iTerm2·Alacritty가 같은 방법을 쓴다고 알려져 있다.
//       이 저장소는 그 프로젝트들의 코드를 보거나 가져오지 않았다.
//
// 안전: 심볼이나 메서드를 못 찾거나 호출이 실패해도 죽지 않고 해당 기능만 꺼진다(원래 동작으로 돌아간다).
//       이 파일은 시험 도구(Tools/osd-lab) 안에서만 쓴다. 본 구현은 SystemBridge에 같은 일을 하는 창 클래스를 둘 예정이다.
// ─────────────────────────────────────────────────────────────────────────────────────────────

/// 비공개 메서드를 덮어쓰는 NSPanel. OSDPanel이 이 클래스를 잇는다.
///
/// `@objc` 메서드는 Objective-C 런타임이 이름(셀렉터)으로 찾아 부른다. AppKit이 `_hasActiveAppearance`를 부르면
/// 부모(NSWindow)의 구현 대신 이 클래스의 것이 먼저 걸린다. Swift가 컴파일 때 아는 선언이 아니므로 `override`는 쓰지 않는다.
/// 이 메서드들은 창 서버나 다른 스레드에서 불릴 수 있어서 `nonisolated`로 두고, 상태는 `Mutex`로 지킨다.
class TrickPanel: NSPanel {
    /// 덮어쓴 메서드가 읽는 값. 메인 스레드가 바꾸고, AppKit·창 서버가 어느 스레드에서든 읽는다.
    private struct Switches: Equatable {
        var activeLook = true
        var cornerMask = true
    }

    /// Mutex 안에 NSImage를 직접 두면 Sendable 검사에 걸려서 상자에 담는다. NSImage는 읽기만 하면 스레드 안전하다.
    private final class MaskBox: @unchecked Sendable {
        let spec: CapsuleMaskSpec.Spec
        let scale: Double
        let image: NSImage
        init(spec: CapsuleMaskSpec.Spec, scale: Double, image: NSImage) {
            self.spec = spec
            self.scale = scale
            self.image = image
        }
    }

    private let switches = Mutex(Switches())
    private let mask = Mutex<MaskBox?>(nil)
    /// 마지막으로 흐림 반지름을 정한 값. 0이었던 창에 0을 다시 보내지 않으려고 둔다.
    private var appliedBlur = 0

    // MARK: 덮어쓴 AppKit 비공개 메서드 (늘 활성 모습)

    @objc nonisolated func _hasActiveAppearance() -> Bool { activeLookAnswer("_hasActiveAppearance") }
    @objc nonisolated func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { activeLookAnswer("_hasActiveAppearanceIgnoringKeyFocus") }
    @objc nonisolated func _hasKeyAppearance() -> Bool { activeLookAnswer("_hasKeyAppearance") }
    @objc nonisolated func _hasMainAppearance() -> Bool { activeLookAnswer("_hasMainAppearance") }

    /// 켜져 있으면 true. 꺼져 있으면 부모(NSPanel·NSWindow)의 원래 구현을 같은 객체에 불러 그 답을 돌려준다(구현이 없으면 false).
    private nonisolated func activeLookAnswer(_ name: String) -> Bool {
        if switches.withLock({ $0.activeLook }) { return true }
        guard let original = Self.originalBoolMethods[name] else { return false }
        return original(self, sel_registerName(name))
    }

    // MARK: 덮어쓴 AppKit 비공개 메서드 (모양 그림)

    @objc nonisolated func _cornerMask() -> NSImage? {
        if switches.withLock({ $0.cornerMask }), let box = mask.withLock({ $0 }) { return box.image }
        return Self.originalCornerMask?(self, sel_registerName("_cornerMask")) as? NSImage
    }

    // MARK: 부모의 원래 구현 찾기

    private typealias BoolMethod = @convention(c) (AnyObject, Selector) -> Bool
    private typealias ObjectMethod = @convention(c) (AnyObject, Selector) -> AnyObject?

    private nonisolated static let boolMethodNames = [
        "_hasActiveAppearance", "_hasActiveAppearanceIgnoringKeyFocus", "_hasKeyAppearance", "_hasMainAppearance",
    ]

    /// NSPanel부터 찾는다(우리 클래스의 덮어쓴 메서드를 건너뛴다). 반환 형식이 BOOL(`B` 또는 `c`)일 때만 쓴다.
    private nonisolated static let originalBoolMethods: [String: BoolMethod] = {
        var found: [String: BoolMethod] = [:]
        for name in boolMethodNames {
            guard let method = class_getInstanceMethod(NSPanel.self, sel_registerName(name)),
                  let encoding = method_getTypeEncoding(method), let first = String(cString: encoding).first, first == "B" || first == "c"
            else { continue }
            found[name] = unsafeBitCast(method_getImplementation(method), to: BoolMethod.self)
        }
        return found
    }()

    /// 반환 형식이 객체(`@`)일 때만 쓴다.
    private nonisolated static let originalCornerMask: ObjectMethod? = {
        guard let method = class_getInstanceMethod(NSPanel.self, sel_registerName("_cornerMask")),
              let encoding = method_getTypeEncoding(method), String(cString: encoding).first == "@"
        else { return nil }
        return unsafeBitCast(method_getImplementation(method), to: ObjectMethod.self)
    }()

    // MARK: 켜고 끄기 (메인 스레드)

    /// 이 Mac에서 쓸 수 있는 비공개 요소를 한 줄씩. `status`와 시작 안내에 보인다.
    static func availabilityLines() -> [String] {
        let present = boolMethodNames.filter { originalBoolMethods[$0] != nil }
        return [
            "늘 활성 모습: NSPanel에 원래 메서드 \(present.count)/\(boolMethodNames.count)개 있음 (없는 것은 덮어써도 AppKit이 부르지 않을 수 있다)",
            "캡슐 모양 그림: NSPanel에 _cornerMask \(originalCornerMask != nil ? "있음" : "없음")",
            "창 뒤 흐림: " + (WindowBlur.isAvailable ? "CGS 함수 찾음" : "CGS 함수를 못 찾음(blur는 거부된다)"),
        ]
    }

    /// 늘 활성 모습과 캡슐 모양을 맞춘다. 창 틀을 정한 뒤에 부른다(그림 크기가 창 크기라서).
    /// 모양이 같으면 그림을 다시 만들지 않는다. 바뀌었으면 만들어 두고 창 서버에 그림자를 다시 만들라고 알린다.
    final func configureTricks(activeLook: Bool, cornerMask enabled: Bool, corner: Double) {
        let new = Switches(activeLook: activeLook, cornerMask: enabled)
        let switchesChanged = switches.withLock { current -> Bool in
            let changed = current != new
            current = new
            return changed
        }
        var maskChanged = false
        if enabled {
            let scale = Double(screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
            if let spec = CapsuleMaskSpec.spec(size: frame.size, corner: corner) {
                let existing = mask.withLock { $0 }
                if existing?.spec != spec || existing?.scale != scale, let image = Self.makeMaskImage(spec, scale: scale) {
                    mask.withLock { $0 = MaskBox(spec: spec, scale: scale, image: image) }
                    maskChanged = true
                }
            }
        }
        if switchesChanged || maskChanged {
            invalidateShadow()
            contentView?.needsDisplay = true
        }
    }

    /// 창 뒤 흐림 반지름을 정한다(0이면 끔). 창 번호가 있어야 하므로 창을 화면에 올린 뒤에 부른다.
    /// 실패하면 이유를 돌려주고, 흐림만 꺼진 채 계속한다.
    final func applyBlur(radius: Int) -> String? {
        guard radius > 0 || appliedBlur != 0 else { return nil }
        switch WindowBlur.apply(radius: radius, windowNumber: windowNumber) {
        case .success:
            appliedBlur = radius
            return nil
        case .failure(let error):
            return "흐림 \(radius) 적용 실패: \(error)"
        }
    }

    /// 캡슐 모양 그림. 부드러운(continuous) 곡선이 아니라 원호 모서리다(캡슐은 양 끝이 반원이다).
    /// 창 서버가 다른 스레드에서 그릴 수도 있어서 그리는 함수를 넘기지 않고 미리 비트맵으로 만들어 둔다.
    private static func makeMaskImage(_ spec: CapsuleMaskSpec.Spec, scale: Double) -> NSImage? {
        let pixels = CapsuleMaskSpec.pixelSize(of: spec.size, scale: scale)
        guard pixels.width > 0, pixels.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels.width, height: pixels.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: CGFloat(pixels.width) / spec.size.width, y: CGFloat(pixels.height) / spec.size.height)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: spec.size), cornerWidth: CGFloat(spec.radius),
                               cornerHeight: CGFloat(spec.radius), transform: nil))
        context.fillPath()
        guard let bitmap = context.makeImage() else { return nil }
        let image = NSImage(cgImage: bitmap, size: spec.size)
        let inset = CGFloat(spec.capInset)
        image.capInsets = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        image.resizingMode = .stretch
        return image
    }
}

/// 창 뒤 배경 흐림. 흐림 세기를 정하는 공개 기능이 없어서 비공개 CoreGraphics 함수를 `dlsym`으로 찾아 부른다.
enum WindowBlur {
    enum BlurError: Error, CustomStringConvertible {
        case unavailable
        case noWindow
        case failed(Int32)

        var description: String {
            switch self {
            case .unavailable: "CGSSetWindowBackgroundBlurRadius 또는 CGSMainConnectionID를 찾지 못함"
            case .noWindow: "창이 아직 화면에 없음(창 번호 없음)"
            case .failed(let code): "CGSSetWindowBackgroundBlurRadius가 오류 \(code)를 돌려줌"
            }
        }
    }

    private typealias MainConnectionFunction = @convention(c) () -> Int32
    private typealias SetBlurRadiusFunction = @convention(c) (Int32, Int32, Int32) -> Int32

    /// 이 Mac에서 쓸 수 있는지(두 함수를 모두 찾았는지)
    static var isAvailable: Bool { mainConnection != nil && setBlurRadius != nil }

    static func apply(radius: Int, windowNumber: Int) -> Result<Void, BlurError> {
        guard let mainConnection, let setBlurRadius else { return .failure(.unavailable) }
        guard windowNumber > 0 else { return .failure(.noWindow) }
        let code = setBlurRadius(mainConnection(), Int32(clamping: windowNumber), Int32(clamping: max(radius, 0)))
        return code == 0 ? .success(()) : .failure(.failed(code))
    }

    private static let mainConnection: MainConnectionFunction? = symbol("CGSMainConnectionID")
    private static let setBlurRadius: SetBlurRadiusFunction? = symbol("CGSSetWindowBackgroundBlurRadius")

    /// RTLD_DEFAULT(= -2): 이미 불러온 모든 라이브러리(CoreGraphics 포함)에서 찾는다.
    private static func symbol<Function>(_ name: String) -> Function? {
        guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(pointer, to: Function.self)
    }
}
