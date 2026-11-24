import IOKit

/// `ioreg.`: 내장 디스플레이의 IORegistry 항목. 외장용 항목(dispext0 등)은 읽지 않고, 값은 변환하지 않는다. (#8)
@MainActor
struct RegistrySource: Source {
    let prefix = "ioreg."
    let title = "IORegistry (내장 디스플레이)"

    /// 키를 읽는 항목.
    private enum Entry: CaseIterable {
        /// disp0 아래 AppleCLCD2 (내장 디스플레이 프레임버퍼, IOMFB 키).
        case framebuffer
        /// AppleARMBacklight (IODisplayParameters).
        case backlightDriver
        /// backlight 항목 (AppleARMBacklight의 부모, 공장 보정값).
        case backlightNode

        var label: String {
            switch self {
            case .framebuffer: "disp0의 AppleCLCD2"
            case .backlightDriver: "AppleARMBacklight"
            case .backlightNode: "backlight"
            }
        }
    }

    /// 읽을 키. prefix는 이 글자로 시작하는 키 전부다.
    private enum Key {
        case exact(String)
        case prefix(String)

        var path: PropertyPath {
            switch self {
            case .exact(let name): [name]
            case .prefix(let start): [start + "*"]
            }
        }
    }

    private static let liveKeys: [(Entry, [Key])] = [
        (.framebuffer, [
            "IOMFBBrightnessLevel", "BLNitsCap", "limit_max_physical_brightness", "Brightness_Scale",
            "brightnessCorrection", "brightnessCorrectionB", "IOMFBBrightnessCompensationEnable",
            "AmbientBrightness", "IOMFBIndicatorNitsCap", "IOMFBIndicatorBrightnessNits",
            "IOMFBBrightnessLevelIDAC", "IOMFBBrightnessLevelMA", "BLMPLimitCfg", "IOMFBDigitalDimmingLevel",
            "BLMVLEDManual",
            // 패널 온도 보정(P2): 읽기만 한다.
            "IOMFBTemperatureCompensationEnable", "DisableTempComp", "PDCGlobalTemp", "set0DTempSensorValue",
        ].map(Key.exact)),
        (.backlightDriver, [.exact("IODisplayParameters")]),
    ]

    private static let constantKeys: [(Entry, [Key])] = [
        (.backlightNode, [.exact("user-accessible-max-nits"), .prefix("nits2mAmps"), .prefix("mA2Nits")]),
        (.backlightDriver, [.exact("backlight-calibration-parameters")]),
    ]

    func read(_ scope: ReadScope) -> SourceReading {
        let groups = scope == .live ? Self.liveKeys : Self.constantKeys
        var entries: [Entry: RegistryEntry] = [:]
        if let driver = RegistryEntry.service(matching: IOServiceMatching("AppleARMBacklight")) {
            entries[.backlightDriver] = driver
            entries[.backlightNode] = driver.parent()
        }
        entries[.framebuffer] = RegistryEntry.service(matching: IOServiceNameMatching("disp0"))?
            .child(conformingTo: "AppleCLCD2")

        var reading = SourceReading()
        for (entry, keys) in groups {
            let paths = keys.map(\.path)
            guard let registryEntry = entries[entry] else {
                reading.append(.failed(prefix: prefix, paths: paths, reason: "\(entry.label) 항목 없음"))
                continue
            }
            reading.append(read(keys, from: registryEntry))
        }
        return reading
    }

    /// 필요한 키만 모은 딕셔너리를 만들어 SourceReading.collect로 펼친다.
    private func read(_ keys: [Key], from entry: RegistryEntry) -> SourceReading {
        var found: [String: PropertyNode] = [:]
        var paths: [PropertyPath] = []
        var all: [String: PropertyNode]?
        for key in keys {
            switch key {
            case .exact(let name):
                found[name] = entry.property(name)
                paths.append([name])
            case .prefix(let start):
                if all == nil, case .dictionary(let properties)? = entry.properties() {
                    all = properties
                }
                let names = (all ?? [:]).keys.filter { $0.hasPrefix(start) }.sorted()
                if names.isEmpty {
                    paths.append(key.path)
                }
                for name in names {
                    found[name] = all?[name]
                    paths.append([name])
                }
            }
        }
        return .collect(prefix: prefix, paths: paths, in: .dictionary(found))
    }
}
