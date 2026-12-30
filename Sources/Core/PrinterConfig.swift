import Foundation

/// Where to find the printer. The access code lives in the Keychain, not here.
struct PrinterConfig: Codable, Equatable {
    var host: String
    var serial: String
    var name: String
    /// SSDP model code ("N7" for the P2S).
    var modelCode: String
    var modelName: String { PrinterModel.name(for: modelCode, serial: serial) }
    var model: PrinterModel? { PrinterModel.find(code: modelCode, serial: serial) }

    var endpoint: (host: String, port: UInt16) { (host, 8883) }
    var reportTopic: String { "device/\(serial)/report" }
    var requestTopic: String { "device/\(serial)/request" }

    /// A serial is always a single, literal MQTT topic component.
    static func isSerial(_ serial: String) -> Bool {
        (8...32).contains(serial.utf8.count) &&
            serial.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) }
    }

    // MARK: - Names

    /// What a printer is called before it has announced its own name: its model and the end of its serial
    /// ("P2S 495").
    static func placeholderName(serial: String, modelCode: String) -> String {
        let model = PrinterModel.find(code: modelCode, serial: serial)
        return "\(model?.name ?? String(localized: "Printer")) \(serial.suffix(3))"
    }

    /// The name is one Bambu Control made up, not one the person chose: the bare serial (in any case) or the
    /// placeholder. The name the printer announces on the network may replace it.
    var hasGeneratedName: Bool {
        name.caseInsensitiveCompare(serial) == .orderedSame
            || name == Self.placeholderName(serial: serial, modelCode: modelCode)
            || name == Self.placeholderName(serial: serial, modelCode: "")
    }

    // MARK: - Saved printers

    /// Keep the first configuration for each printer.
    static func deduplicated(_ configs: [PrinterConfig]) -> [PrinterConfig] {
        var seen: Set<String> = []
        var result: [PrinterConfig] = []
        for var config in configs {
            config.serial = config.serial.uppercased()
            guard isSerial(config.serial), seen.insert(config.serial).inserted else { continue }
            result.append(config)
        }
        return result
    }
}
