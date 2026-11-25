import AppKit

/// 내장 디스플레이 NSScreen의 지금 EDR headroom 읽기. 테스트는 가짜로 바꾼다. (R5 S1)
@MainActor
public protocol ScreenHeadroomReading: AnyObject {
    /// `maximumExtendedDynamicRangeColorComponentValue`. 내장 디스플레이의 NSScreen이 없으면 nil
    func currentHeadroom() -> Double?
}

/// 공개 API `NSScreen.maximumExtendedDynamicRangeColorComponentValue`를 읽는다.
///
/// 이 값은 앱이 AppKit 이벤트를 처리해야 갱신된다(PR #44, 추론). 메인 런 루프가 도는 앱 안에서 부른다.
@MainActor
public final class BuiltInScreenHeadroom: ScreenHeadroomReading {
    public init() {}

    public func currentHeadroom() -> Double? {
        guard let display = builtInDisplayID() else { return nil }
        let screenNumber = NSDeviceDescriptionKey("NSScreenNumber")
        // 화면 구성이 바뀔 수 있어 읽을 때마다 찾는다.
        guard let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[screenNumber] as? NSNumber)?.uint32Value == display
        }) else { return nil }
        return Double(screen.maximumExtendedDynamicRangeColorComponentValue)
    }
}
