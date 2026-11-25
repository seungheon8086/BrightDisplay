import Darwin

/// 기종 식별자(예: `MacBookPro18,1`). 공개 함수 `sysctlbyname("hw.model")`로 읽는다. 못 읽으면 nil. (R5 Q10, D8)
public func hardwareModelIdentifier() -> String? {
    var size = 0
    guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return nil }
    let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    return String(decoding: bytes, as: UTF8.self)
}
