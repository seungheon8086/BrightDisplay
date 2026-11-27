import Foundation

/// 직전 밝기 위치 저장소. 정상 종료 때 한 번 쓰고, 다음 시작 때 "직전 밝기로"가 읽는다. (FR-8, #84, P5)
///
/// 값은 메뉴 슬라이더 위치(0.0–2.0)다. 범위 검사는 읽는 쪽(`BrightnessController`)이 한 곳에서 한다. 저장소는 있는 그대로 돌려준다.
@MainActor
public protocol LastPositionStore: AnyObject {
    /// 저장된 위치. 저장한 적이 없으면 nil
    func load() -> Double?
    func save(_ position: Double)
}

/// UserDefaults에 Double 하나로 저장한다.
@MainActor
public final class UserDefaultsLastPositionStore: LastPositionStore {
    public static let key = "lastBrightnessPosition"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> Double? {
        // `double(forKey:)`는 키가 없어도 0.0을 주므로, 있는지는 `object(forKey:)`로 따로 본다.
        guard let number = defaults.object(forKey: Self.key) as? NSNumber else { return nil }
        return number.doubleValue
    }

    public func save(_ position: Double) {
        defaults.set(position, forKey: Self.key)
    }
}
