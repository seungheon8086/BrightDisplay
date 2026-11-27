import BrightnessCore
import Foundation

/// 시작할 때 밝기 (FR-8, #84)
///
/// 상태 머신은 바꾸지 않았다. 슬라이더 값으로 만든 상태 머신에 이미 있는 사건 `.menuSliderMoved(to:)`를 넣어 원하는 위치로 간다.
/// 이 사건은 1.0 이하면 `setSystemBrightness`, 1.0 초과면 `setSystemBrightness(1.0)` + `applyBoost`, 막는 이유가 있으면 1.0 + `notify`를 낸다.
/// 공개 `menuSliderMoved(to:)`가 아니라 내부 `send`를 직접 쓴다. 미리 데우기와 복원 취소 규칙이 섞이지 않게 하려는 것이다.
///
/// ## 안전 (P5)
/// - 부스트 복원은 지난번이 정상 종료였을 때만 한다. 크래시 표식이 있으면 하지 않고 크래시 복구 알림만 띄운다.
/// - 복원은 엔진이 쓸 수 있다고 확인된 뒤에 한 번만 한다. 확인이 늦어지는 동안 사용자가 밝기를 움직이면 취소한다.
/// - 저장값이 이상하면(없음·NaN·0.0–2.0 밖) "지금 밝기 그대로"처럼 아무것도 하지 않는다.
extension BrightnessController {
    /// 저장된 위치가 쓸 수 있는 값인가. 이 범위 검사는 여기 한 곳에서만 한다.
    static func validLastPosition(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (0.0...2.0).contains(value) else { return nil }
        return value
    }

    /// `start()`에서 `warmUp(.start)` 전에 부른다.
    func applyStartBrightness() {
        let choice = settings.startBrightness
        switch choice {
        case .current:
            AppLog.startBrightness.notice("시작 밝기 current → 아무것도 하지 않음")
        case .full:
            // probe를 기다리지 않는다. 슬라이더를 1.0으로 쓰는 데는 엔진이 필요 없다. macOS가 나중에 바꿔도 덮어쓰지 않는다 (Q2-5).
            guard sliderIsUsable else {
                AppLog.startBrightness.notice("시작 밝기 full → 슬라이더가 없어 하지 않음")
                return
            }
            AppLog.startBrightness.notice("시작 밝기 full → 슬라이더 1.0")
            send(.menuSliderMoved(to: 1.0))
        case .last:
            guard sliderIsUsable else {
                AppLog.startBrightness.notice("시작 밝기 last → 슬라이더가 없어 하지 않음")
                return
            }
            guard let position = Self.validLastPosition(lastPosition?.load()) else {
                AppLog.startBrightness.notice("시작 밝기 last → 저장값이 없거나 범위 밖이라 current처럼")
                return
            }
            if position <= 1.0 {
                AppLog.startBrightness.notice("시작 밝기 last \(position, privacy: .public) → 슬라이더에 바로 씀")
                send(.menuSliderMoved(to: position))
            } else if crashRecoveryPending {
                // 지난번이 부스트 중 비정상 종료였다. 부스트로 되돌리지 않고 크래시 복구만 한다 (Q2-3 ②).
                AppLog.startBrightness.notice("시작 밝기 last \(position, privacy: .public) → 크래시 표식이 있어 복원하지 않음")
            } else {
                pendingRestorePosition = position
                AppLog.startBrightness.notice("시작 밝기 last \(position, privacy: .public) → probe 기다림")
            }
        }
    }

    /// 복원 대기를 지운다. 대기 중이 아니면 아무것도 하지 않는다.
    func cancelPendingRestore(_ why: String) {
        guard let position = pendingRestorePosition else { return }
        pendingRestorePosition = nil
        AppLog.startBrightness.notice("복원 취소 \(position, privacy: .public): \(why, privacy: .public)")
    }

    /// 첫 probe가 끝났다. 사용 불가면 대기를 지우고(나중에 사용 가능이 되어도 복원하지 않음), 사용 가능이면 조건을 확인한다.
    func startBrightnessProbeFinished(isAvailable: Bool) {
        guard pendingRestorePosition != nil else { return }
        guard isAvailable else {
            cancelPendingRestore("첫 probe가 사용 불가")
            return
        }
        restoreProbeAvailable = true
        restorePendingIfReady()
    }

    /// 시작 때 자동 밝기 읽기가 끝났다.
    func startBrightnessAutoBrightnessReadFinished() {
        autoBrightnessReadFinished = true
        restorePendingIfReady()
    }

    /// 첫 probe가 "사용 가능"이고 자동 밝기 읽기가 끝났으면 한 번만 복원한다 (Q2-3 ①).
    /// 막는 이유(자동 밝기 켬·따름 끔)가 있으면 상태 머신이 슬라이더 1.0 + 알림을 낸다 (Q2-3 ④). OSD는 띄우지 않는다 (⑤).
    private func restorePendingIfReady() {
        guard let position = pendingRestorePosition, restoreProbeAvailable, autoBrightnessReadFinished, !isShuttingDown else { return }
        pendingRestorePosition = nil
        guard sleepReasons.isEmpty else {
            AppLog.startBrightness.notice("복원 취소 \(position, privacy: .public): 잠자기·잠금 이유가 걸려 있음")
            return
        }
        AppLog.startBrightness.notice("복원 \(position, privacy: .public)")
        send(.menuSliderMoved(to: position))
    }

    /// 정상 종료 때 직전 위치를 저장한다. 부스트를 풀기 **전**에 불러야 한다 (Q2-4).
    /// 설정이 "직전 밝기로"가 아니어도 저장한다. 나중에 설정을 바꿔도 바로 쓰인다.
    func saveLastPositionForShutdown() {
        guard let lastPosition else { return }
        guard sliderIsUsable else {
            AppLog.startBrightness.notice("직전 위치를 저장하지 않음: 슬라이더를 쓸 수 없음")
            return
        }
        // 복원을 기다리는 중에 끝나면 밝기는 아직 안 바뀐 것이다. 지금 위치를 저장하면 지난번 값을 지우게 된다.
        guard pendingRestorePosition == nil else {
            AppLog.startBrightness.notice("직전 위치를 저장하지 않음: 복원을 기다리는 중이라 저장값을 그대로 둠")
            return
        }
        var position = machine.state.position
        // 일반 상태의 위치는 마지막으로 들은 슬라이더 값이다. Control Center에서 바꿨다면 어긋났을 수 있어서 한 번 더 읽는다.
        if case .normal = machine.state, let live = runner.currentSliderValue() {
            position = live
        }
        lastPosition.save(position)
        AppLog.startBrightness.notice("직전 위치 저장 \(position, privacy: .public)")
    }
}
