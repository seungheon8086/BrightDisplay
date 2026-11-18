import Foundation

/// 키 경로. 딕셔너리는 키, 배열은 번호("0", "1", …)가 한 칸이다.
typealias PropertyPath = [String]

/// "a.b.c" 형식으로 적은 키 경로를 나눈다. 읽는 키 이름에는 점이 없다.
func propertyPath(_ dotted: String) -> PropertyPath {
    dotted.split(separator: ".").map(String.init)
}

/// plist·IORegistry 값을 담는 트리. (#8)
enum PropertyNode: Equatable, Sendable {
    case dictionary([String: PropertyNode])
    case array([PropertyNode])
    case value(ProbeValue)

    /// Foundation 객체(plist, IORegistry 속성)에서 만든다. 모르는 타입이면 nil.
    init?(_ object: Any) {
        switch object {
        case let number as NSNumber:
            // NSNumber는 불값·정수·소수를 모두 담으므로 CF 타입으로 원래 종류를 가린다.
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .value(.bool(number.boolValue))
            } else if CFNumberIsFloatType(number) {
                self = .value(.real(number.doubleValue))
            } else {
                self = .value(.integer(number.int64Value))
            }
        case let string as String:
            self = .value(.string(string))
        case let data as Data:
            self = .value(.data(data))
        case let date as Date:
            self = .value(.date(date))
        case let dictionary as [String: Any]:
            self = .dictionary(dictionary.compactMapValues(PropertyNode.init))
        case let array as [Any]:
            self = .array(array.compactMap(PropertyNode.init))
        default:
            return nil
        }
    }

    /// 키 경로 아래의 항목. 없으면 nil.
    func node(at path: PropertyPath) -> PropertyNode? {
        var current = self
        for component in path {
            switch current {
            case .dictionary(let children):
                guard let child = children[component] else { return nil }
                current = child
            case .array(let elements):
                guard let index = Int(component), elements.indices.contains(index) else { return nil }
                current = elements[index]
            case .value:
                return nil
            }
        }
        return current
    }

    /// 아래의 값을 모두 (경로, 값)으로 펼친다. 딕셔너리는 키 이름 순, 배열은 번호 순.
    func flattened() -> [(path: PropertyPath, value: ProbeValue)] {
        switch self {
        case .value(let value):
            return [([], value)]
        case .dictionary(let children):
            return children.sorted { $0.key < $1.key }.flatMap { key, child in
                child.flattened().map { ([key] + $0.path, $0.value) }
            }
        case .array(let elements):
            return elements.enumerated().flatMap { index, element in
                element.flattened().map { ([String(index)] + $0.path, $0.value) }
            }
        }
    }
}
