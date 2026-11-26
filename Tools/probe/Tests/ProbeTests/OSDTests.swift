import Testing
@testable import probe

@Suite("osd show 인자 해석")
struct OSDShowArgumentsTests {
    @Test("기본값: image·fade·priority는 생략할 수 있다")
    func defaults() throws {
        let parsed = try OSDShowArguments.parse(["--filled", "8", "--total", "16"]).get()
        #expect(parsed == OSDShowArguments(
            filled: 8, total: 16,
            image: OSDShowArguments.defaultImage,
            fadeMilliseconds: OSDShowArguments.defaultFadeMilliseconds,
            priority: OSDShowArguments.defaultPriority
        ))
    }

    @Test("옵션 순서는 상관없고, 선택 옵션은 준 값을 쓴다")
    func explicitValues() throws {
        let parsed = try OSDShowArguments.parse(
            ["--priority", "7", "--total", "32", "--image", "3", "--filled", "24", "--fade-ms", "800"]
        ).get()
        #expect(parsed == OSDShowArguments(filled: 24, total: 32, image: 3, fadeMilliseconds: 800, priority: 7))
    }

    @Test("경계: total 1과 64, filled 0과 total은 받는다", arguments: [(0, 1), (1, 1), (0, 64), (64, 64)])
    func boundariesAccepted(filled: Int, total: Int) {
        #expect(throws: Never.self) {
            try OSDShowArguments.parse(["--filled", "\(filled)", "--total", "\(total)"]).get()
        }
    }

    @Test("범위 밖은 거부한다 (total 0·65, filled 음수·total 초과)", arguments: [(0, 0), (0, 65), (-1, 16), (17, 16)])
    func outOfRangeRejected(filled: Int, total: Int) {
        let result = OSDShowArguments.parse(["--filled", "\(filled)", "--total", "\(total)"])
        guard case .failure(.outOfRange) = result else {
            Issue.record("범위 밖인데 거부하지 않음: \(result)")
            return
        }
    }

    @Test("fade 범위 밖, image·priority 음수는 거부한다")
    func optionalOutOfRange() {
        for extra in [["--fade-ms", "99"], ["--fade-ms", "30001"], ["--image", "-1"], ["--priority", "-1"]] {
            let result = OSDShowArguments.parse(["--filled", "1", "--total", "2"] + extra)
            guard case .failure(.outOfRange) = result else {
                Issue.record("거부하지 않음: \(extra)")
                continue
            }
        }
    }

    @Test("필수 옵션 없음, 값 없음, 숫자 아님, 모르는 옵션, 중복은 사용법 오류")
    func usageErrors() {
        let cases: [[String]] = [
            [], ["--total", "16"], ["--filled", "1"],
            ["--filled", "1", "--total"], ["--filled", "x", "--total", "16"],
            ["--filled", "1", "--total", "16", "--bogus", "1"],
            ["--filled", "1", "--filled", "2", "--total", "16"],
        ]
        for arguments in cases {
            let result = OSDShowArguments.parse(arguments)
            guard case .failure(.usage) = result else {
                Issue.record("사용법 오류가 아님: \(arguments) → \(result)")
                continue
            }
        }
    }
}

@Suite("Objective-C 타입 인코딩 비교")
struct OSDEncodingTests {
    // 가짜 문자열이다. 실제 OSDManager의 인코딩이 아니다.
    let hypothesis = "v52@0:8q16I24I28I32I36I40B48"

    @Test("쪼개기: 숫자를 버리고 반환형과 인자 형식만 남긴다")
    func parsesSignature() {
        #expect(OSDEncoding.parse(hypothesis) == .init(returnType: "v", arguments: ["@", ":", "q", "I", "I", "I", "I", "I", "B"]))
        #expect(OSDEncoding.parse("@16@0:8") == .init(returnType: "@", arguments: ["@", ":"]))
    }

    @Test("포인터·한정자는 뒤따르는 형식과 한 덩어리")
    func qualifiers() {
        #expect(OSDEncoding.parse("v32@0:8^f16r^i24")?.arguments == ["@", ":", "^f", "r^i"])
    }

    @Test("크기·위치 숫자가 달라도 형식이 같으면 같다")
    func sameIgnoringOffsets() {
        #expect(OSDEncoding.compare(actual: "v48@0:8q16I24I28I32I36I40B44", hypothesis: hypothesis) == .match)
        #expect(OSDEncoding.compare(actual: hypothesis, hypothesis: hypothesis) == .match)
    }

    @Test("인자 수가 다르면 다르다")
    func argumentCountDiffers() {
        let fewer = "v48@0:8q16I24I28I32I36B40"
        guard case .mismatch(let reason) = OSDEncoding.compare(actual: fewer, hypothesis: hypothesis) else {
            Issue.record("같다고 나옴")
            return
        }
        #expect(reason.contains("인자 수"))
        let more = hypothesis + "I56"
        #expect(OSDEncoding.compare(actual: more, hypothesis: hypothesis) != .match)
    }

    @Test("형식 문자가 하나라도 다르면 다르다 (정수 폭, 부호, 불리언 표기)")
    func formatCharacterDiffers() {
        for actual in [
            "v52@0:8i16I24I28I32I36I40B48",  // q → i
            "v52@0:8q16i24I28I32I36I40B48",  // I → i
            "v52@0:8q16I24I28I32I36I40c48",  // B → c
            "v52@0:8q16I24I28I32f36I40B48",  // I → f
        ] {
            guard case .mismatch(let reason) = OSDEncoding.compare(actual: actual, hypothesis: hypothesis) else {
                Issue.record("같다고 나옴: \(actual)")
                continue
            }
            #expect(reason.contains("형식이 다름"))
        }
    }

    @Test("반환형이 다르면 다르다")
    func returnTypeDiffers() {
        #expect(OSDEncoding.compare(actual: "i52@0:8q16I24I28I32I36I40B48", hypothesis: hypothesis) != .match)
    }

    @Test("해석할 수 없는 인코딩은 같다고 하지 않는다 (빈 문자열, 구조체, self·_cmd 없음)")
    func unparseableNeverMatches() {
        #expect(OSDEncoding.compare(actual: "", hypothesis: hypothesis) != .match)
        #expect(OSDEncoding.compare(actual: "v40@0:8{CGRect=dd}16", hypothesis: hypothesis) != .match)
        #expect(OSDEncoding.compare(actual: "vqIIIIIB", hypothesis: hypothesis) != .match)
        #expect(OSDEncoding.compare(actual: hypothesis, hypothesis: "") != .match)
    }
}
