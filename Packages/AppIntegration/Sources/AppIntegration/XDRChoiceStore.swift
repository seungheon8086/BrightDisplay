import Foundation

/// 메뉴 "XDR" 토글의 마지막 선택 저장소. (#104 결정 A, F1)
///
/// 값은 `Bool?`이다: true = 사용자가 XDR을 켰다, false = 껐다(Apple Display P3-500), nil = 고른 적 없음.
/// 종료 때 엔진은 XDR로 되돌리지만 이 값은 지우지 않고, 다음 실행 때 false면 다시 적용한다.
@MainActor
public protocol XDRChoiceStore: AnyObject {
    /// 마지막 선택. 고른 적 없으면 nil
    var choice: Bool? { get }
    /// 선택을 저장한다. nil이면 지운다(고른 적 없음으로).
    func save(_ enabled: Bool?)
}

/// UserDefaults에 키 `"xdrMenuChoice"`로 둔다. UserDefaults에는 "값 없음"을 담을 수 없으므로,
/// nil은 키를 지워서 나타내고 읽을 때 키가 없으면 nil로 돌려준다.
@MainActor
public final class UserDefaultsXDRChoiceStore: XDRChoiceStore {
    public static let key = "xdrMenuChoice"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var choice: Bool? {
        // `bool(forKey:)`는 키가 없어도 false를 주므로, 있는지는 `object(forKey:)`로 따로 본다. Bool이 아닌 값은 nil이다.
        defaults.object(forKey: Self.key) as? Bool
    }

    public func save(_ enabled: Bool?) {
        if let enabled {
            defaults.set(enabled, forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
    }
}
