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
}
