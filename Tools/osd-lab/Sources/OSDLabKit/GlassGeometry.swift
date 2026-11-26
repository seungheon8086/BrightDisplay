import CoreGraphics
import Foundation

/// 캡슐 모양 그림(비공개 `_cornerMask`에 돌려줄 늘어나는 비트맵)의 크기와 `capInsets` 계산. 화면 없이 시험할 수 있게 순수 함수로 뗐다.
/// 그림 그리기와 비공개 메서드 호출은 PrivateWindowTricks.swift에 있다.
enum CapsuleMaskSpec {
    struct Spec: Equatable {
        /// 그림 크기(pt). 창 크기와 같다. 같아야 늘리지 않고 모서리 그림이 그대로 창 모양이 된다.
        let size: CGSize
        /// 실제로 그린 모서리 반지름(pt). 창의 반쪽(너비·높이 중 작은 쪽의 절반)을 넘지 않는다.
        let radius: Double
        /// 네 변의 `capInsets`(pt). 모서리 반지름과 같다. 창 크기가 조금 달라지면 가운데만 늘어난다.
        var capInset: Double { radius }
    }

    /// 창 크기와 모서리 값에서 그림 규격을 낸다. 크기가 유한한 양수가 아니거나 모서리가 NaN이면 nil(그림을 만들지 않는다).
    /// 모서리는 0 이상으로 올리고, 창의 반쪽을 넘으면 자른다(corner 100인 65pt 높이 창은 반지름 32.5의 캡슐이다).
    static func spec(size: CGSize, corner: Double) -> Spec? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0, !corner.isNaN else { return nil }
        let radius = min(max(corner, 0), Double(min(size.width, size.height)) / 2)
        return Spec(size: size, radius: radius)
    }

    /// 비트맵 화소 크기(올림). scale은 화소 / pt.
    static func pixelSize(of size: CGSize, scale: Double) -> (width: Int, height: Int) {
        (Int((Double(size.width) * scale).rounded(.up)), Int((Double(size.height) * scale).rounded(.up)))
    }
}

/// 배경을 포함한 영역 캡처의 틀 계산(창 목록 좌표: 왼쪽 위 원점, y 아래로).
enum RegionFrame {
    /// 창 틀 둘레 여백(pt). 지시문이 정한 값.
    static let margin = 20.0

    /// 창 틀에 여백을 더하고 화면 안으로 자른 영역. 화면과 겹치지 않거나 값이 유한하지 않으면 nil.
    static func region(around window: CGRect, margin: Double = RegionFrame.margin, within display: CGRect) -> CGRect? {
        guard margin.isFinite, margin >= 0,
              window.minX.isFinite, window.minY.isFinite, window.width.isFinite, window.height.isFinite,
              display.width > 0, display.height > 0
        else { return nil }
        let padded = window.insetBy(dx: CGFloat(-margin), dy: CGFloat(-margin))
        let clipped = padded.intersection(display)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return nil }
        return clipped
    }

    /// 화면 왼쪽 위를 원점으로 한 영역(ScreenCaptureKit `sourceRect` 좌표).
    static func relative(_ region: CGRect, to display: CGRect) -> CGRect {
        CGRect(x: region.minX - display.minX, y: region.minY - display.minY, width: region.width, height: region.height)
    }

    /// 창과 가장 많이 겹치는 화면의 번호. 어느 화면과도 겹치지 않으면 nil.
    static func bestDisplayIndex(for window: CGRect, displays: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for (index, display) in displays.enumerated() {
            let overlap = window.intersection(display)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > 0, area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }
}
