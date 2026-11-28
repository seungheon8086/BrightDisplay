import CoreGraphics
import Foundation

/// 메뉴바 항목 하나. 손쉬운 사용 API가 읽은 값이다. 틀은 손쉬운 사용 좌표(화면 왼쪽 위가 원점, y가 아래로)다.
struct MenuBarItemInfo: Equatable, Sendable {
    var identifier: String?
    var frame: CGRect?

    /// 시스템 메뉴바 항목의 id와 틀을 고른다. macOS 27에서는 항목이 `AXGroup`(`AXHostingView`)이고
    /// 틀은 그 그룹에 있지만 `AXIdentifier`는 그룹 아래 `AXMenuBarItem`에 있다.
    /// - id: 그룹 자신의 것이 있으면 그것, 없으면 자식 중 처음 나오는 것. 빈 문자열은 없는 것으로 본다.
    /// - 틀: 그룹의 것, 없으면 id를 준 자식의 것. id를 그룹이 줬는데 그룹 틀이 없으면 nil.
    static func resolve(ownIdentifier: String?, ownFrame: CGRect?, children: [MenuBarItemInfo]) -> MenuBarItemInfo {
        func usable(_ id: String?) -> String? { id.flatMap { $0.isEmpty ? nil : $0 } }
        if let id = usable(ownIdentifier) {
            return MenuBarItemInfo(identifier: id, frame: ownFrame)
        }
        guard let source = children.first(where: { usable($0.identifier) != nil }) else {
            return MenuBarItemInfo(identifier: nil, frame: ownFrame)
        }
        return MenuBarItemInfo(identifier: source.identifier, frame: ownFrame ?? source.frame)
    }
}

/// OSD 가로 위치를 어떻게 정할지. `OSDGeometry.windowFrame`의 입력이다.
enum OSDPlacement: Equatable {
    /// 제어 센터 항목 가운데(AppKit 좌표). 못 읽었으면 nil이고 그러면 고정 위치다.
    case anchor(CGRect?)
    /// 고른 화면의 가로 가운데
    case screenCenter
}

/// `OSDGeometry.windowFrame`이 실제로 쓴 방법
enum OSDPlacementMethod: Equatable {
    /// 화면 가로 가운데
    case center
    /// 제어 센터 항목 가운데
    case anchor
    /// 화면 오른쪽 기준 고정 위치
    case fixed
}

/// OSD의 모양·위치 계산. 화면이나 창 없이 계산만 하므로 `swift test`로 확인한다. (#63)
enum OSDGeometry {
    // MARK: 모양 (캡슐 너비·높이만 설정이다, FR-4·FR-10, #75)

    /// 캡슐 크기의 기본값. 실제 크기는 설정(`OSDAppearance.capsuleSize`)이고, 배치 함수는 크기를 인자로 받는다.
    static let defaultCapsuleSize = CGSize(width: OSDAppearance.defaultCapsuleWidth, height: OSDAppearance.defaultCapsuleHeight)
    static let iconPointSize: CGFloat = 26
    /// 아이콘 칸의 한 변. osd-lab과 같게 글자 크기의 1.3배다.
    static let iconSide: CGFloat = 26 * 1.3
    static let leftInset: CGFloat = 18
    static let iconBarGap: CGFloat = 10
    /// 막대 오른쪽 여백. osd-lab 2차 캡처에서 잰 값이다(osd-lab은 18이라 진짜보다 약 11pt 길었다).
    static let barRightInset: CGFloat = 30.5
    static let cellCount = 16
    static let cellGap: CGFloat = 1
    static let barThickness: CGFloat = 4.5
    static let barCornerRadius: CGFloat = 2.25

    // MARK: 위치

    /// 캡슐 가운데의 세로 위치: 화면 위에서 아래로 75pt (진짜 창 틀 y 33 + 154/2 − 35)
    static let centerFromTop: CGFloat = 75
    /// 고정 위치일 때 캡슐 가운데의 가로 위치: 화면 오른쪽에서 왼쪽으로 190.5pt (진짜 창 틀 오른쪽 7pt + 367/2)
    static let fallbackCenterFromRight: CGFloat = 190.5
    /// 캡슐과 화면 가장자리 사이의 최소 여백. 진짜 OSD 기록(osd-lab 20261126-222346)에서 잰 값이다.
    /// 시계를 "시각만"으로 줄인 기록(real-002)에서 진짜 OSD는 항목 가운데(≈1617)에 못 가고,
    /// 캡슐 오른쪽 끝 1717에서 멈췄다. 화면 폭 1728 − 1717 = 11pt.
    /// 왼쪽 여백은 진짜 기록이 없다. 좌우 대칭이라고 본 추론이다.
    static let screenEdgeInset: CGFloat = 11
    /// 제어 센터 항목으로 보는 `AXIdentifier`의 일부. 확인함: `com.apple.menuextra.controlcenter`(2026-11-27, #69)
    static let controlCenterIdentifierKeyword = "controlcenter"

    /// 캡슐의 모서리 반지름. 늘 높이의 절반이다(캡슐). 유리·불투명 캡슐·창 모양 그림이 모두 이 값을 쓴다.
    static func cornerRadius(capsuleSize: CGSize) -> CGFloat {
        capsuleSize.height / 2
    }

    /// 아이콘의 틀(캡슐 안, 왼쪽 아래 원점). 왼쪽 여백은 그대로고 세로 가운데. 크기는 캡슐을 따라 바뀌지 않는다.
    static func iconFrame(capsuleSize: CGSize) -> CGRect {
        CGRect(x: leftInset, y: (capsuleSize.height - iconSide) / 2, width: iconSide, height: iconSide)
    }

    /// 막대의 틀(캡슐 안, 왼쪽 아래 원점). 세로 가운데. 왼쪽·오른쪽 여백과 두께는 그대로고 너비만 캡슐 너비를 따라 바뀐다.
    static func barFrame(capsuleSize: CGSize) -> CGRect {
        let x = leftInset + iconSide + iconBarGap
        return CGRect(x: x, y: (capsuleSize.height - barThickness) / 2, width: capsuleSize.width - x - barRightInset, height: barThickness)
    }

    /// 손쉬운 사용 좌표(왼쪽 위 원점)의 틀을 AppKit 좌표(왼쪽 아래 원점)로 바꾼다.
    /// - Parameter primaryScreenHeight: 메뉴바가 있는 화면(`NSScreen.screens.first`)의 높이. 두 좌표계는 그 화면의 위·아래 모서리를 원점으로 삼는다.
    static func appKitFrame(fromAccessibilityFrame frame: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryScreenHeight - frame.minY - frame.height, width: frame.width, height: frame.height)
    }

    /// 진짜 OSD가 화면 가운데에 뜨는 때인가. 지금 공간의 메뉴 막대가 자동 숨김 모드이면 가운데다(`docs/research/native-osd.md`, #86).
    /// - 전체 화면: 전체 화면에서 막대를 보이게 하는 설정이 꺼져 있으면(없는 것도 꺼짐) 가운데
    /// - 데스크탑(전체 화면이 아니거나 못 읽음): 데스크탑에서 막대를 가리는 설정이 켜져 있으면 가운데
    /// 값이 nil(키가 없음, 권한이 없어 못 읽음)이면 false로 본다.
    static func centersOnScreen(isFullScreen: Bool?, hidesOnDesktop: Bool?, showsInFullScreen: Bool?) -> Bool {
        if isFullScreen ?? false {
            return !(showsInFullScreen ?? false)
        }
        return hidesOnDesktop ?? false
    }

    /// 읽은 메뉴바 항목 중 제어 센터 항목. 틀을 읽은 것만 본다. 없으면 nil.
    static func controlCenterItem(in items: [MenuBarItemInfo]) -> MenuBarItemInfo? {
        items.first { item in
            item.frame != nil && (item.identifier?.lowercased().contains(controlCenterIdentifierKeyword) ?? false)
        }
    }

    /// OSD 창의 틀(AppKit 좌표). 창 틀은 캡슐 크기와 같다(그림자 여백이 없다).
    /// - Parameters:
    ///   - placement: `.screenCenter`면 화면 가로 가운데. `.anchor(item)`이면 제어 센터 항목 가운데(AppKit 좌표), 못 읽었거나 다른 화면의 항목이면 고정 위치
    ///   - screenFrame: 고른 화면의 틀(AppKit 좌표). 여러 화면이면 원점이 (0, 0)이 아닐 수 있다
    ///   - capsuleSize: 설정한 캡슐 크기. 가장자리 `screenEdgeInset` 자르기도 이 너비로 계산한다.
    /// - Returns: 틀과 쓴 방법. 세로는 어느 방법이든 같다. 가운데가 가장자리 쪽이라 잘렸어도 방법은 그대로다.
    static func windowFrame(placement: OSDPlacement, screenFrame: CGRect, capsuleSize: CGSize) -> (frame: CGRect, method: OSDPlacementMethod) {
        let centerY = screenFrame.maxY - centerFromTop
        var centerX = screenFrame.maxX - fallbackCenterFromRight
        var method = OSDPlacementMethod.fixed
        switch placement {
        case .screenCenter:
            centerX = screenFrame.midX
            method = .center
        case .anchor(let anchor):
            // 항목이 고른 화면 위에 있을 때만 쓴다(다른 화면의 메뉴바 항목이면 고정 위치).
            if let anchor, screenFrame.contains(CGPoint(x: anchor.midX, y: anchor.midY)) {
                centerX = anchor.midX
                method = .anchor
            }
        }
        // 캡슐이 화면 가장자리에서 screenEdgeInset 안쪽에 머물게 가운데를 자른다. 고정 위치도 자른다:
        // 가운데가 오른쪽에서 190.5pt라서 너비가 359pt를 넘으면 가장자리 여백이 11pt보다 줄기 때문이다.
        let halfWidth = capsuleSize.width / 2
        let lowest = screenFrame.minX + screenEdgeInset + halfWidth
        let highest = screenFrame.maxX - screenEdgeInset - halfWidth
        centerX = lowest <= highest ? min(max(centerX, lowest), highest) : screenFrame.midX
        return (CGRect(x: centerX - capsuleSize.width / 2, y: centerY - capsuleSize.height / 2, width: capsuleSize.width, height: capsuleSize.height), method)
    }

    // MARK: 테두리

    /// 테두리 그라데이션의 시작점(밝은 쪽)과 끝점(어두운 쪽). 0–1 단위 좌표, **y가 위로 커진다**(macOS의 `CALayer` 기본).
    /// 0° = 시작이 위, 90° = 시작이 오른쪽(시계 방향).
    static func rimGradientPoints(angleDegrees: Double) -> (start: CGPoint, end: CGPoint) {
        let radians = angleDegrees * .pi / 180
        let dx = sin(radians) / 2
        let dy = cos(radians) / 2
        return (CGPoint(x: 0.5 + dx, y: 0.5 + dy), CGPoint(x: 0.5 - dx, y: 0.5 - dy))
    }

    /// 테두리 선의 경로. 캡슐을 두께의 절반만큼 안으로 줄인 둥근 사각형이다(선이 캡슐 밖으로 번지지 않게).
    /// 두께가 너무 커도 크기가 음수가 되지 않는다.
    static func rimMask(size: CGSize, width: Double) -> (rect: CGRect, cornerRadius: CGFloat) {
        let shortSide = min(size.width, size.height)
        let inset = min(max(CGFloat(width) / 2, 0), shortSide / 2)
        let rect = CGRect(x: inset, y: inset, width: size.width - 2 * inset, height: size.height - 2 * inset)
        return (rect, max(shortSide / 2 - inset, 0))
    }

    // MARK: 막대

    /// 칸 하나가 가로로 차지하는 자리와 채움 비율(0–1)
    struct Cell: Equatable {
        var x: CGFloat
        var width: CGFloat
        var baseFraction: Double
        var boostFraction: Double
    }

    /// 막대 안의 칸 배치와 칸마다 채움 비율. 칸 너비는 모두 같고 칸 사이 간격도 같다. 칸이 안 들어가면 빈 배열.
    static func cells(barWidth: CGFloat, bar: OSDBar) -> [Cell] {
        let count = CGFloat(cellCount)
        let cellWidth = (barWidth - cellGap * (count - 1)) / count
        guard barWidth.isFinite, cellWidth > 0 else { return [] }
        return (0..<cellCount).map { index in
            Cell(
                x: CGFloat(index) * (cellWidth + cellGap),
                width: cellWidth,
                baseFraction: min(max(bar.baseFill - Double(index), 0), 1),
                boostFraction: min(max(bar.boostFill - Double(index), 0), 1)
            )
        }
    }
}
