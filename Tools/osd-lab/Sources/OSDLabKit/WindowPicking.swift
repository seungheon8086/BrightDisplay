import CoreGraphics
import Foundation

/// 창 목록(`CGWindowListCopyWindowInfo`)의 한 항목. 창 이름은 읽지 않는다(화면 기록 권한 없이도 쓸 수 있는 값만).
struct WindowEntry: Equatable, Sendable {
    let id: UInt32
    let ownerName: String
    let ownerPID: Int32
    let layer: Int
    /// 전역 디스플레이 좌표: 주 디스플레이 왼쪽 위가 원점이고 y는 아래로 늘어난다.
    let frame: CGRect
    let alpha: Double
    let isOnscreen: Bool
}

enum WindowPicking {
    /// OSD 후보의 크기 한계(pt). 메뉴바 항목보다 크고, 전체 화면 창보다 작은 창만 후보다.
    static let candidateWidth: ClosedRange<CGFloat> = 80...800
    static let candidateHeight: ClosedRange<CGFloat> = 30...500
    /// 일반 창(레이어 0)보다 위에 떠야 후보다. 알림처럼 위에 뜨는 창이 OSD와 같은 부류다.
    static let minimumLayer = 1

    /// 이전 목록에 없던 창 가운데 OSD로 보이는 창. 레이어가 높은 것부터, 같으면 창 번호 순.
    /// 우리 프로세스의 창은 뺀다. 무엇이 OSD인지 소유자 이름으로는 가리지 않는다(알 수 없다). 후보를 모두 돌려주고 사용자가 기록에서 본다.
    static func newCandidates(before: [WindowEntry], after: [WindowEntry], ownPID: Int32) -> [WindowEntry] {
        let known = Set(before.map(\.id))
        return after
            .filter { entry in
                !known.contains(entry.id) && entry.ownerPID != ownPID && entry.isOnscreen && entry.alpha > 0
                    && entry.layer >= minimumLayer
                    && candidateWidth.contains(entry.frame.width) && candidateHeight.contains(entry.frame.height)
            }
            .sorted { $0.layer != $1.layer ? $0.layer > $1.layer : $0.id < $1.id }
    }

    /// 제어 센터가 메뉴바에 그린 항목 창들. 소유자 이름이 제어 센터이고, 메뉴바 높이이고, 화면 맨 위에 붙은 창.
    /// 창 이름을 읽지 않으므로 어느 것이 "제어 센터" 아이콘인지는 가리지 못한다. 왼쪽부터 모두 돌려준다.
    static func controlCenterItems(in windows: [WindowEntry]) -> [WindowEntry] {
        windows
            .filter { entry in
                let owner = entry.ownerName.lowercased().replacingOccurrences(of: " ", with: "")
                return owner == "controlcenter" && entry.isOnscreen && entry.frame.height <= 60 && entry.frame.minY <= 8
                    && entry.frame.width > 0
            }
            .sorted { $0.frame.minX < $1.frame.minX }
    }

    /// 창 하나가 목록에서 사라졌는지(또는 화면에서 내려갔는지).
    static func isStillVisible(id: UInt32, in windows: [WindowEntry]) -> Bool {
        windows.contains { $0.id == id && $0.isOnscreen && $0.alpha > 0 }
    }
}

enum Geometry {
    /// 창 목록 좌표(왼쪽 위 원점, y 아래로)의 틀을 AppKit 화면 좌표(왼쪽 아래 원점, y 위로)로 바꾼다.
    /// - Parameter primaryScreenHeight: 주 디스플레이(원점이 있는 화면)의 높이(pt)
    static func appKitFrame(fromWindowListFrame frame: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryScreenHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    static func windowListFrame(fromAppKitFrame frame: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryScreenHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    /// 창 목록 좌표의 기준 틀 중심에서 (offsetX 오른쪽, offsetY 아래)만큼 옮긴 자리에 size 크기의 틀을 둔다. 창 목록 좌표를 돌려준다.
    static func placedFrame(reference: CGRect, size: CGSize, offsetX: Double, offsetY: Double) -> CGRect {
        CGRect(
            x: reference.midX - size.width / 2 + offsetX,
            y: reference.midY - size.height / 2 + offsetY,
            width: size.width, height: size.height
        )
    }

    /// 기준 틀이 없을 때의 추정 위치(창 목록 좌표): 화면 오른쪽 위, 메뉴바 아래. 추측이다.
    static func estimatedFrame(screen: CGRect, size: CGSize, menuBarHeight: CGFloat = 38, margin: CGFloat = 12) -> CGRect {
        CGRect(x: screen.maxX - size.width - margin, y: screen.minY + menuBarHeight + margin, width: size.width, height: size.height)
    }
}
