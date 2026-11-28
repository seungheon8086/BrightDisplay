import Foundation
import SystemBridge

/// 긴급 해제 단축키 설정 (FR-8, #90)
extension BrightnessController {
    /// 긴급 해제 단축키 조합을 저장한다. 종료 중이거나 같은 값이면 아무것도 하지 않는다.
    ///
    /// 설정만 저장한다. 부스트·엔진·상태 머신은 건드리지 않는다(`setStartBrightness`와 같은 모양).
    /// 키를 실제로 등록하고 푸는 일은 `EmergencyHotKeyModel`이 한다. 이 함수는 등록에 성공한 조합만 받는다.
    public func setEmergencyHotKey(_ combo: HotKeyCombo) {
        guard !isShuttingDown, combo != settings.emergencyHotKey else { return }
        let old = settings.emergencyHotKey
        settings.emergencyHotKey = combo
        persistSettings()
        AppLog.settings.notice("긴급 키를 바꿈: \(old.displayText, privacy: .public) → \(combo.displayText, privacy: .public)")
    }
}
