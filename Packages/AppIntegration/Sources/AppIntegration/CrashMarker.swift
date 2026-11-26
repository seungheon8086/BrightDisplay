import Foundation

/// "부스트 중" 표식 저장소. 앱이 부스트 중에 크래시하거나 `kill -9`로 죽으면 표식이 남아, 다음 실행이 밝기를 되돌린다. (R6 C1 Q13, P5)
@MainActor
public protocol CrashMarkerStore: AnyObject {
    var isSet: Bool { get }
    func set(_ isSet: Bool)
}

/// UserDefaults에 Bool 하나로 저장한다.
@MainActor
public final class UserDefaultsCrashMarker: CrashMarkerStore {
    public static let key = "boostWasActive"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var isSet: Bool { defaults.bool(forKey: Self.key) }

    public func set(_ isSet: Bool) {
        defaults.set(isSet, forKey: Self.key)
    }
}
