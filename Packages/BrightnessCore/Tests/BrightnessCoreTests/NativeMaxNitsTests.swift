import Testing
@testable import BrightnessCore

@Suite("NativeMaxNits")
struct NativeMaxNitsTests {
    @Test("500nit는 받아들인다")
    func acceptsTypicalValue() throws {
        let n100 = try NativeMaxNits(500)
        #expect(n100.value == 500)
    }

    @Test("NaN은 notANumber로 거부한다")
    func rejectsNaN() {
        #expect(throws: NativeMaxNitsError.notANumber) {
            try NativeMaxNits(.nan)
        }
    }

    @Test("0과 음수는 notPositive로 거부한다", arguments: [0.0, -0.0, -1.0, -500.0, -Double.infinity])
    func rejectsNonPositive(value: Double) {
        #expect(throws: NativeMaxNitsError.notPositive(value)) {
            try NativeMaxNits(value)
        }
    }

    @Test("1000 이상은 notBelowCap으로 거부한다", arguments: [1000.0, 1000.0001, 1600.0, Double.infinity])
    func rejectsAtOrAboveCap(value: Double) {
        #expect(throws: NativeMaxNitsError.notBelowCap(value)) {
            try NativeMaxNits(value)
        }
    }
}
