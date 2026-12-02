import BoostEngines
import Foundation
import SystemBridge

/// 엔진의 `PresetRestoreStore`를 UserDefaults에 둔다. (#104 결정 4, F2)
///
/// 부스트 때문에 프리셋을 바꾸기 **전에** 엔진이 원래 프리셋 ID를 여기에 적고, 되돌린 것을 확인하면 지운다.
/// 앱이 도중에 죽거나 종료 대기(3초) 안에 되돌리지 못하면 값이 남고, 다음 실행의 `restoreSystemValues()`가 보고 되돌린다.
///
/// 키 `"presetBeforeBoost"`에 소문자 16진수 32글자로 둔다. 읽은 값이 그 모양이 아니면 nil로 읽는다(지우지는 않는다).
/// 사람이 손으로 고친 값이나 다른 버전의 값을 엉뚱한 프리셋으로 쓰지 않으려는 것이다.
@MainActor
public final class UserDefaultsPresetRestoreStore: PresetRestoreStore {
    public static let key = "presetBeforeBoost"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var savedPresetID: DisplayPresetID? {
        // 문자열이 아닌 값(숫자 등)은 `string(forKey:)`가 nil을 준다. 형식 검사는 `DisplayPresetID(hex:)`가 한다.
        defaults.string(forKey: Self.key).flatMap { DisplayPresetID(hex: $0) }
    }

    public func save(_ id: DisplayPresetID?) {
        if let id {
            defaults.set(id.description, forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
    }
}
