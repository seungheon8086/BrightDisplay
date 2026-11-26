import Foundation

/// Objective-C 메서드 타입 인코딩을 다루는 순수 함수들. 화면도 비공개 API도 쓰지 않는다. (#63)
///
/// 인코딩 예: `v52@0:8q16I24I28I32I36I40B48` — 반환형 `v`, 전체 인자 크기 52,
/// 그다음 `인자형식 + 스택 위치`가 인자 수만큼 이어진다. 첫 둘은 늘 self(`@`)와 _cmd(`:`)다.
enum OSDEncoding {
    /// 인코딩을 반환형과 인자 형식 목록으로 쪼갠 것. 숫자(크기·위치)는 버린다.
    /// 인자 목록은 self(`@`)와 _cmd(`:`)를 포함한다.
    struct Signature: Equatable {
        var returnType: String
        var arguments: [String]
    }

    /// 쪼갤 수 없으면 nil: 빈 문자열, self·_cmd로 시작하지 않는 것,
    /// 구조체·배열·공용체(`{`, `[`, `(`)처럼 이 도구가 다루지 않는 모양.
    static func parse(_ encoding: String) -> Signature? {
        var types: [String] = []
        var pending = ""  // 한정자·포인터 기호는 뒤따르는 형식 문자와 한 덩어리다.
        for character in encoding {
            if character.isNumber || character == "-" {
                continue  // 크기·위치
            }
            if "{[(".contains(character) { return nil }
            pending.append(character)
            if !qualifierCharacters.contains(character) {
                types.append(pending)
                pending = ""
            }
        }
        guard pending.isEmpty, types.count >= 3 else { return nil }
        let arguments = Array(types.dropFirst())
        guard arguments[0] == "@", arguments[1] == ":" else { return nil }
        return Signature(returnType: types[0], arguments: arguments)
    }

    /// const(r), in(n), inout(N), out(o), bycopy(O), byref(R), oneway(V), 포인터(^).
    private static let qualifierCharacters: Set<Character> = ["r", "n", "N", "o", "O", "R", "V", "^"]

    enum Comparison: Equatable {
        case match
        /// 다른 이유를 한국어 한 줄로.
        case mismatch(reason: String)
    }

    /// 반환형, 인자 수, 인자마다의 형식 문자가 모두 같아야 `.match`다.
    /// 정수 폭(`i`와 `q`)이 달라도 다르다고 본다. 틀리게 부르면 죽을 수 있으므로 느슨하게 맞추지 않는다.
    static func compare(actual: String, hypothesis: String) -> Comparison {
        guard let expected = parse(hypothesis) else {
            return .mismatch(reason: "가설 인코딩을 해석할 수 없음: \(hypothesis)")
        }
        guard let found = parse(actual) else {
            return .mismatch(reason: "실제 인코딩을 해석할 수 없음: \(actual)")
        }
        if found.returnType != expected.returnType {
            return .mismatch(reason: "반환형이 다름 (가설 \(expected.returnType), 실제 \(found.returnType))")
        }
        if found.arguments.count != expected.arguments.count {
            return .mismatch(
                reason: "인자 수가 다름 (가설 \(expected.arguments.count - 2), 실제 \(found.arguments.count - 2); self·_cmd 제외)"
            )
        }
        for (index, pair) in zip(expected.arguments, found.arguments).enumerated() where pair.0 != pair.1 {
            return .mismatch(reason: "\(index)번째 형식이 다름 (가설 \(pair.0), 실제 \(pair.1); 0·1번은 self·_cmd)")
        }
        return .match
    }
}
