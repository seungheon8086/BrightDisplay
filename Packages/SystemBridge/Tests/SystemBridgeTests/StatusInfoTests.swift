import Foundation
import SystemBridge
import Testing

/// `corebrightnessdiag status-info` 출력 해석 (#34에서 옮김)
@Suite("CoreBrightness 출력 해석")
struct StatusInfoTests {
    @Test("corebrightnessdiag 출력에서 내장 디스플레이의 DisplayBrightnessCap을 꺼낸다")
    func statusInfo() throws {
        let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict>
              <key>CBDisplayInfo</key><array>
                <dict><key>UUID</key><string>EXT</string><key>builtIn</key><false/></dict>
                <dict><key>UUID</key><string>BUILTIN</string><key>builtIn</key><true/></dict>
              </array>
              <key>CBDisplays</key><dict>
                <key>EXT</key><dict><key>Display</key><dict><key>DisplayBrightnessCap</key><real>111</real></dict></dict>
                <key>BUILTIN</key><dict><key>Display</key><dict><key>DisplayBrightnessCap</key><real>1000.5</real></dict></dict>
              </dict>
            </dict></plist>
            junk after plist
            """
        #expect(try StatusInfo.displayBrightnessCap(from: Data(plist.utf8)) == 1000.5)
        #expect(throws: DisplayBrightnessCapError.self) { try StatusInfo.displayBrightnessCap(from: Data("not a plist".utf8)) }
    }

    @Test("status: 내장 디스플레이의 cap·headroom·requested·자동 밝기를 꺼내고, 없는 키는 nil이다")
    func status() throws {
        let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict>
              <key>CBDisplayInfo</key><array>
                <dict><key>UUID</key><string>BUILTIN</string><key>builtIn</key><true/></dict>
              </array>
              <key>CBDisplays</key><dict>
                <key>BUILTIN</key><dict>
                  <key>Display</key><dict>
                    <key>DisplayBrightnessCap</key><real>1000</real>
                    <key>EDRState</key><dict>
                      <key>Headroom</key><real>1.2</real>
                      <key>RequestedHeadroom</key><real>16</real>
                    </dict>
                  </dict>
                  <key>AutoBrightness</key><dict><key>CBAutoBrightnessEnabled</key><true/></dict>
                </dict>
              </dict>
            </dict></plist>
            """
        #expect(try StatusInfo.status(from: Data(plist.utf8))
            == CoreBrightnessStatus(displayBrightnessCap: 1000, headroom: 1.2, requestedHeadroom: 16, autoBrightnessEnabled: true))

        let missing = plist.replacingOccurrences(of: "<key>RequestedHeadroom</key><real>16</real>", with: "")
            .replacingOccurrences(of: "<key>DisplayBrightnessCap</key><real>1000</real>", with: "")
        let status = try StatusInfo.status(from: Data(missing.utf8))
        #expect(status.requestedHeadroom == nil)
        #expect(status.displayBrightnessCap == nil)
        #expect(status.headroom == 1.2)
        #expect(throws: DisplayBrightnessCapError.self) { try StatusInfo.displayBrightnessCap(from: Data(missing.utf8)) }
    }

    /// 내장 디스플레이 항목 하나를 가진 status-info plist. `edrState`는 `EDRState` 안에 들어갈 조각이다.
    private func plist(edrState: String) -> Data {
        Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict>
              <key>CBDisplayInfo</key><array>
                <dict><key>UUID</key><string>BUILTIN</string><key>builtIn</key><true/></dict>
              </array>
              <key>CBDisplays</key><dict>
                <key>BUILTIN</key><dict>
                  <key>Display</key><dict><key>EDRState</key><dict>\(edrState)</dict></dict>
                </dict>
              </dict>
            </dict></plist>
            """.utf8)
    }

    @Test("AvailableHeadroom: 있으면 읽고, 없으면 nil이고, 숫자가 아니면 nil이다 (#104)")
    func availableHeadroom() throws {
        let present = try StatusInfo.status(from: plist(edrState: "<key>Headroom</key><real>1.2</real><key>AvailableHeadroom</key><real>7.09</real>"))
        #expect(present.availableHeadroom == 7.09)
        #expect(present.headroom == 1.2)

        let absent = try StatusInfo.status(from: plist(edrState: "<key>Headroom</key><real>1.2</real>"))
        #expect(absent.availableHeadroom == nil)

        // 형이 다르면(글자) 숫자로 읽지 못해 nil이다. 다른 값은 영향받지 않는다.
        let wrongType = try StatusInfo.status(from: plist(edrState: "<key>Headroom</key><real>1.2</real><key>AvailableHeadroom</key><string>big</string>"))
        #expect(wrongType.availableHeadroom == nil)
        #expect(wrongType.headroom == 1.2)
    }
}
