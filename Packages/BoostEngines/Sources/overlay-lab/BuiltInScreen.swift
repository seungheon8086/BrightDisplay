import SystemBridge
import AppKit
import LabSupport

/// 내장 디스플레이 값 읽기. 모두 읽기만 하는 공개 API다.
enum BuiltInScreen {
    /// NSScreen EDR 값 세 개. 내장 디스플레이가 없으면 nil
    @MainActor
    static func edrValues() -> ScreenEDR? {
        let screen = NSScreen.screens.first { screen in
            guard let displayID = screen.cgDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(displayID) != 0
        }
        guard let screen else { return nil }
        return ScreenEDR(
            current: Double(screen.maximumExtendedDynamicRangeColorComponentValue),
            potential: Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue),
            reference: Double(screen.maximumReferenceExtendedDynamicRangeColorComponentValue)
        )
    }

    /// 현재 디스플레이 모드의 화소 크기(예: 3456 × 2234). 내장 디스플레이가 없으면 nil
    static func pixelSize() -> (width: Int, height: Int)? {
        guard let builtIn = builtInDisplayID(),
              let mode = CGDisplayCopyDisplayMode(builtIn)
        else { return nil }
        return (mode.pixelWidth, mode.pixelHeight)
    }
}
