import Foundation

/// snapshot 머리에 보여 줄 기종과 macOS 버전. (#8)
enum SystemInfo {
    /// 예: "MacBookPro18,1"
    static var model: String? {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// 예: "Version 27.2.1 (Build 26B131)"
    static var osVersion: String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }
}
