import Testing
@testable import BrightnessCore

@Suite("boostFactor")
struct BoostFactorTests {
    /// 여러 N100에서 성질을 확인할 때 쓰는 값. 0단계 측정 전이라 500 근처와 끝값 근처를 함께 본다.
    static let sampleN100s: [Double] = [1, 123.456, 450, 480, 500, 517.3, 600, 999, 999.999]

    /// requirements §4 표: N100 = 500일 때 부스트 0–16칸의 nit.
    static let spec500: [Double] = [
        500, 522, 545, 569, 595, 621, 648, 677, 707,
        738, 771, 805, 841, 878, 917, 958, 1000,
    ]

    @Test("N100 = 500일 때 16칸의 nit가 requirements §4 표와 ±0.5nit 안에서 맞는다")
    func matchesSpecTable() throws {
        let n100 = try NativeMaxNits(500)
        for (step, expectedNits) in Self.spec500.enumerated() {
            let position = 1.0 + Double(step) / 16.0
            let nits = boostFactor(at: position, n100: n100) * n100.value
            #expect(abs(nits - expectedNits) <= 0.5, "칸 \(step): \(nits)nit, 표 \(expectedNits)nit")
        }
    }

    @Test("위치 0.0–1.0의 배율은 1.0이다")
    func noBoostUpToOne() throws {
        let n100 = try NativeMaxNits(500)
        for i in 0...64 {
            let position = Double(i) / 64.0
            #expect(boostFactor(at: position, n100: n100) == 1.0, "위치 \(position)")
        }
    }

    @Test("위치 2.0의 배율은 1000/N100이다")
    func fullBoostAtTwo() throws {
        let n500 = try NativeMaxNits(500)
        #expect(boostFactor(at: 2.0, n100: n500) == 2.0)

        for value in Self.sampleN100s {
            let n100 = try NativeMaxNits(value)
            let factor = boostFactor(at: 2.0, n100: n100)
            let expected = 1000 / value
            // 1000/N100을 곱했을 때 1000을 넘는 N100에서는 한 ulp 아래로 내려간다.
            #expect(abs(factor - expected) <= expected.ulp, "N100 \(value)")
        }
    }

    @Test("위치가 커질 때 배율이 줄어들지 않는다", arguments: sampleN100s)
    func monotonic(value: Double) throws {
        let n100 = try NativeMaxNits(value)
        var previous = boostFactor(at: -0.5, n100: n100)
        for i in 0...2560 {
            let position = -0.5 + Double(i) / 1024.0  // -0.5 … 2.0
            let factor = boostFactor(at: position, n100: n100)
            #expect(factor >= previous, "위치 \(position)")
            previous = factor
        }
    }

    @Test("범위 밖 입력은 끝값으로 맞춘다")
    func clampsOutOfRange() throws {
        let n100 = try NativeMaxNits(500)
        #expect(boostFactor(at: -1.0, n100: n100) == 1.0)
        #expect(boostFactor(at: -.infinity, n100: n100) == 1.0)
        #expect(boostFactor(at: 2.5, n100: n100) == boostFactor(at: 2.0, n100: n100))
        #expect(boostFactor(at: .infinity, n100: n100) == boostFactor(at: 2.0, n100: n100))
    }

    @Test("NaN의 배율은 1.0이다 (부스트 끔)")
    func nanIsNoBoost() throws {
        let n100 = try NativeMaxNits(500)
        #expect(boostFactor(at: .nan, n100: n100) == 1.0)
    }

    @Test("어떤 입력에서도 배율 × N100 ≤ 1000이다", arguments: sampleN100s)
    func neverExceedsCap(value: Double) throws {
        let n100 = try NativeMaxNits(value)
        var positions: [Double] = [
            .nan, -.infinity, -1, 0, 1, 1.5, 2, 2.0.nextUp, 3, 100, .greatestFiniteMagnitude, .infinity,
        ]
        positions += (0...2048).map { Double($0) / 1024.0 }
        for position in positions {
            let nits = boostFactor(at: position, n100: n100) * value
            #expect(nits <= 1000, "위치 \(position): \(nits)nit")
        }
    }
}
