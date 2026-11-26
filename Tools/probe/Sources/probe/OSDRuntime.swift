import Darwin
import Foundation
import ObjectiveC

/// OSD.framework를 실행 중에 불러와 Objective-C 런타임으로 들여다본다. 링크하지 않는다. (#63)
/// 읽기만 하는 부분(불러오기, 클래스 찾기, 메서드 목록)은 화면을 바꾸지 않는다.
enum OSDRuntime {
    static let frameworkPath = "/System/Library/PrivateFrameworks/OSD.framework/OSD"
    static let className = "OSDManager"

    /// 불러오기와 클래스 찾기 결과. 실패하면 이유를 한국어로 담는다.
    static func loadManagerClass() -> Result<AnyClass, ProbeFailure> {
        guard dlopen(frameworkPath, RTLD_LAZY | RTLD_LOCAL) != nil else {
            let reason = dlerror().map { String(cString: $0) } ?? "이유 모름"
            return .failure(ProbeFailure("OSD.framework를 불러올 수 없음 (\(reason))"))
        }
        guard let cls = NSClassFromString(className) else {
            return .failure(ProbeFailure("클래스 없음: \(className)"))
        }
        return .success(cls)
    }

    /// 메서드 하나: 선택자 이름과 타입 인코딩.
    struct MethodInfo: Equatable {
        let selector: String
        let encoding: String
    }

    /// 클래스(인스턴스 메서드)나 메타클래스(클래스 메서드)에 직접 정의된 메서드. 상위 클래스 것은 빠진다.
    static func methods(of cls: AnyClass) -> [MethodInfo] {
        var count: UInt32 = 0
        guard let list = class_copyMethodList(cls, &count) else { return [] }
        defer { free(list) }
        return (0..<Int(count)).map { index in
            let method = list[index]
            return MethodInfo(
                selector: NSStringFromSelector(method_getName(method)),
                encoding: method_getTypeEncoding(method).map { String(cString: $0) } ?? ""
            )
        }.sorted { $0.selector < $1.selector }
    }

    /// 이름에 `OSD`가 든 등록된 클래스 이름 전부. OSDManager 자신도 들어 있다.
    static func classNamesContainingOSD() -> [String] {
        let total = objc_getClassList(nil, 0)
        guard total > 0 else { return [] }
        var classes = [AnyClass?](repeating: nil, count: Int(total))
        let filled = classes.withUnsafeMutableBufferPointer { buffer -> Int32 in
            let pointer = AutoreleasingUnsafeMutablePointer<AnyClass>(buffer.baseAddress!)
            return objc_getClassList(pointer, total)
        }
        return classes.prefix(Int(filled)).compactMap { $0 }
            .map { NSStringFromClass($0) }
            .filter { $0.contains("OSD") }
            .sorted()
    }
}
