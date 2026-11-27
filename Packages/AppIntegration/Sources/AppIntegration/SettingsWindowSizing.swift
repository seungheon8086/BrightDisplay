import CoreGraphics

/// 설정 창 높이 계산. 내용이 화면보다 길어도 창이 화면 안에 들어오게 한다. (#75)
/// 창과 화면 없이 계산만 하므로 `swift test`로 확인한다. 앱은 이 값으로 창을 움직인다.
public enum SettingsWindowSizing {
    /// 창 높이를 화면에서 이만큼 덜 쓴다(위아래 여유 합계, pt).
    public static let screenMargin: CGFloat = 40
    /// 화면이 아주 작아도 창이 이보다 낮아지지는 않는다(pt).
    public static let minimumWindowHeight: CGFloat = 200

    /// 창이 가질 수 있는 가장 큰 높이(제목 막대·도구 막대 포함). 화면의 `visibleFrame` 높이에서 여유를 뺀 값이다.
    public static func maxWindowHeight(visibleHeight: CGFloat) -> CGFloat {
        guard visibleHeight.isFinite else { return minimumWindowHeight }
        return max(visibleHeight - screenMargin, minimumWindowHeight)
    }

    /// 탭 내용이 가질 수 있는 가장 큰 높이. 창 최대 높이에서 제목 막대·도구 막대 높이(`chromeHeight`)를 뺀다.
    /// 내용이 이보다 길면 스크롤된다. 0보다 작아지지 않는다.
    public static func maxContentHeight(visibleHeight: CGFloat, chromeHeight: CGFloat) -> CGFloat {
        max(maxWindowHeight(visibleHeight: visibleHeight) - max(chromeHeight, 0), 0)
    }

    /// 창을 `size`로 바꿀 때의 틀. 창 위쪽 끝과 왼쪽 끝은 그대로 둔다.
    /// 높이가 화면에 안 들어오면 `maxWindowHeight`로 자르고, 창이 `visible` 밖으로 빠져나가면 안으로 옮긴다
    /// (아래가 화면 아래로 나가면 위로 올리고, 위가 화면 위로 나가면 내린다).
    /// - Parameters:
    ///   - current: 지금 창 틀
    ///   - size: 바라는 창 크기(제목 막대·도구 막대 포함)
    ///   - visible: 창이 있는 화면의 `visibleFrame`. 모르면 nil(자르지도 옮기지도 않는다)
    public static func topAnchoredFrame(current: CGRect, size: CGSize, visible: CGRect?) -> CGRect {
        var height = size.height
        if let visible { height = min(height, maxWindowHeight(visibleHeight: visible.height)) }
        var frame = CGRect(x: current.minX, y: current.maxY - height, width: size.width, height: height)
        guard let visible else { return frame }
        if frame.minY < visible.minY { frame.origin.y = visible.minY }
        if frame.maxY > visible.maxY { frame.origin.y = visible.maxY - frame.height }
        return frame
    }
}
