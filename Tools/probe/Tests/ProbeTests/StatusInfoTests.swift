import Foundation
import Testing
@testable import probe

/// 테스트용 status-info 출력. 실제 출력을 복사하지 않고 짧게 직접 만들었다. UUID와 값은 지어낸 것이다.
/// 외장 디스플레이(앞)와 내장 디스플레이(뒤) 두 개가 있다.
private let sampleOutput = Data("""
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CBDisplayInfo</key>
    <array>
        <dict>
            <key>UUID</key><string>EXTERNAL-0000</string>
            <key>builtIn</key><false/>
        </dict>
        <dict>
            <key>UUID</key><string>BUILTIN-1111</string>
            <key>builtIn</key><true/>
        </dict>
    </array>
    <key>CBDisplays</key>
    <dict>
        <key>EXTERNAL-0000</key>
        <dict>
            <key>Display</key>
            <dict><key>DisplayNitsKey</key><real>111.5</real></dict>
        </dict>
        <key>BUILTIN-1111</key>
        <dict>
            <key>Display</key>
            <dict>
                <key>DisplayNitsKey</key><real>222.12345678901234</real>
                <key>BrightnessLimit</key><integer>300</integer>
                <key>DisplayBrightnessCap</key><real>1200.5</real>
                <key>EDRState</key>
                <dict>
                    <key>SDR</key><real>0.75</real>
                    <key>Headroom</key><real>1.5</real>
                </dict>
                <key>AppliedCompensations</key>
                <dict><key>HarmonyEnabled</key><true/></dict>
                <key>Slider</key>
                <dict>
                    <key>M1</key><real>2.5</real>
                    <key>B1</key><real>-1.25</real>
                </dict>
            </dict>
            <key>BrightnessControlCapabilities</key>
            <dict>
                <key>ThermalMitigation</key><integer>2</integer>
                <key>ThermalMitigationMinCap</key><integer>300</integer>
            </dict>
            <key>ColorModule</key>
            <dict>
                <key>ColorModule</key>
                <dict>
                    <key>ColorRamp</key>
                    <dict>
                        <key>ColorRampWhitePointTarget</key>
                        <array><real>0.25</real><real>0.375</real></array>
                    </dict>
                </dict>
            </dict>
        </dict>
    </dict>
</dict>
</plist>
""".utf8)

private func reading(_ keys: String...) -> SourceReading {
    StatusInfo.reading(from: sampleOutput, prefix: "cbd.", paths: keys.map(propertyPath))
}

@Suite("corebrightnessdiag 출력에서 키 경로로 값 꺼내기")
struct StatusInfoTests {
    @Test("있는 키: 내장 디스플레이 항목의 값을 꺼내고, 열 이름에 UUID가 없다")
    func existingKey() {
        let result = reading("Display.DisplayNitsKey")
        #expect(result.columns == ["cbd.Display.DisplayNitsKey"])
        #expect(result.values == ["cbd.Display.DisplayNitsKey": .real(222.12345678901234)])
        #expect(result.problems.isEmpty)
    }

    @Test("중첩된 키")
    func nestedKey() {
        let result = reading("Display.EDRState.SDR", "Display.AppliedCompensations.HarmonyEnabled")
        #expect(result.values == [
            "cbd.Display.EDRState.SDR": .real(0.75),
            "cbd.Display.AppliedCompensations.HarmonyEnabled": .bool(true),
        ])
    }

    @Test("없는 키: 열은 남기고 값은 비우며, 이유에 키 경로를 적는다")
    func missingKey() {
        let result = reading("Display.DisplayNitsKey", "Display.EDRState.Missing", "Nope")
        #expect(result.columns == ["cbd.Display.DisplayNitsKey", "cbd.Display.EDRState.Missing", "cbd.Nope"])
        #expect(result.values.keys.sorted() == ["cbd.Display.DisplayNitsKey"])
        #expect(result.problems == ["키 없음: Display.EDRState.Missing, Nope"])
    }

    @Test("값 아래로 더 들어가는 경로는 없는 키로 본다")
    func pathThroughValue() {
        #expect(reading("Display.DisplayNitsKey.Deeper").values.isEmpty)
    }

    @Test("plist의 정수·소수·불값 종류를 그대로 둔다")
    func keepsValueKinds() {
        let result = reading("Display.BrightnessLimit", "Display.EDRState.Headroom", "Display.AppliedCompensations.HarmonyEnabled")
        #expect(result.values["cbd.Display.BrightnessLimit"] == .integer(300))
        #expect(result.values["cbd.Display.EDRState.Headroom"] == .real(1.5))
        #expect(result.values["cbd.Display.AppliedCompensations.HarmonyEnabled"] == .bool(true))
    }

    @Test("열·전력 상한 키 (R3): 표본 plist에서 경로로 꺼낸다")
    func thermalCapKeys() {
        let result = reading(
            "Display.DisplayBrightnessCap",
            "BrightnessControlCapabilities.ThermalMitigation",
            "BrightnessControlCapabilities.ThermalMitigationMinCap")
        #expect(result.values == [
            "cbd.Display.DisplayBrightnessCap": .real(1200.5),
            "cbd.BrightnessControlCapabilities.ThermalMitigation": .integer(2),
            "cbd.BrightnessControlCapabilities.ThermalMitigationMinCap": .integer(300),
        ])
        #expect(result.problems.isEmpty)
    }

    @MainActor
    @Test("열·전력 상한 키 (R3): 바뀌는 값과 고정값 목록에 들어 있다")
    func thermalCapKeysAreListed() {
        #expect(CoreBrightnessSource.liveKeys.contains(["Display", "DisplayBrightnessCap"]))
        #expect(CoreBrightnessSource.constantKeys.contains(["BrightnessControlCapabilities", "ThermalMitigation"]))
        #expect(CoreBrightnessSource.constantKeys.contains(["BrightnessControlCapabilities", "ThermalMitigationMinCap"]))
    }

    @Test("배열은 원소마다 열 하나 (.0, .1)")
    func arrayElements() {
        let result = reading("ColorModule.ColorModule.ColorRamp.ColorRampWhitePointTarget")
        #expect(result.columns == [
            "cbd.ColorModule.ColorModule.ColorRamp.ColorRampWhitePointTarget.0",
            "cbd.ColorModule.ColorModule.ColorRamp.ColorRampWhitePointTarget.1",
        ])
        #expect(result.values["cbd.ColorModule.ColorModule.ColorRamp.ColorRampWhitePointTarget.1"] == .real(0.375))
    }

    @Test("딕셔너리는 아래 값마다 열 하나 (키 이름 순)")
    func dictionaryElements() {
        #expect(reading("Display.Slider").columns == ["cbd.Display.Slider.B1", "cbd.Display.Slider.M1"])
    }

    @Test("내장 디스플레이가 없으면 모든 열을 비우고 이유를 적는다")
    func noBuiltInDisplay() {
        let output = Data("""
        <plist version="1.0"><dict>
            <key>CBDisplayInfo</key>
            <array><dict><key>UUID</key><string>EXTERNAL-0000</string><key>builtIn</key><false/></dict></array>
            <key>CBDisplays</key><dict/>
        </dict></plist>
        """.utf8)
        let result = StatusInfo.reading(from: output, prefix: "cbd.", paths: [["Display", "DisplayNitsKey"]])
        #expect(result.columns == ["cbd.Display.DisplayNitsKey"])
        #expect(result.values.isEmpty)
        #expect(result.problems == ["내장 디스플레이 항목 없음"])
    }

    @Test("plist가 아니면 출력 형식이 다르다고 적는다")
    func notAPlist() {
        #expect(throws: ProbeFailure("출력 형식이 다름: plist가 아님")) {
            try StatusInfo.builtInDisplay(in: Data("not a plist".utf8))
        }
    }
}

@Suite("PropertyNode")
struct PropertyNodeTests {
    @Test("IORegistry 같은 Foundation 딕셔너리를 펼친다")
    func flattensFoundationDictionary() throws {
        let object: [String: Any] = [
            "BrightnessMilliNits": ["value": 123_456, "max": 999_999],
            "enabled": true,
            "scale": 0.5,
            "raw": Data([0xab, 0x01]),
        ]
        let node = try #require(PropertyNode(object))
        let flat = node.flattened().map { ($0.path.joined(separator: "."), $0.value) }
        #expect(flat.map(\.0) == ["BrightnessMilliNits.max", "BrightnessMilliNits.value", "enabled", "raw", "scale"])
        #expect(flat.map(\.1) == [.integer(999_999), .integer(123_456), .bool(true), .data(Data([0xab, 0x01])), .real(0.5)])
    }
}
