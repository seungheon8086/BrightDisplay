import CoreGraphics

/// 내장 디스플레이의 CGDirectDisplayID. 덮개를 닫아 꺼져 있으면 nil. 읽기만 하는 공개 API다.
package func builtInDisplayID() -> CGDirectDisplayID? {
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
    var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
    return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
}
