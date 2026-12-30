import Foundation

/// A printer that announced itself on the local network.
struct DiscoveredPrinter: Identifiable, Equatable {
    var id: String { serial }
    var serial: String
    var host: String
    var name: String
    var modelCode: String
    var firmware: String?
    /// "lan" (LAN Only mode) or "cloud".
    var connectMode: String?
    var lastSeen: Date

    var modelName: String { PrinterModel.name(for: modelCode, serial: serial) }

    static func parse(_ text: String, sender: String) -> DiscoveredPrinter? {
        guard text.hasPrefix("NOTIFY") || text.hasPrefix("HTTP/1.1 200") else { return nil }
        var headers: [String: String] = [:]
        for line in text.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["nt"]?.contains("bambulab") == true || headers["st"]?.contains("bambulab") == true,
              let rawSerial = headers["usn"], !rawSerial.isEmpty else { return nil }
        // Match the case used everywhere a session is stored (PrinterIdentity and setup both uppercase the
        // serial), so a printer that announces a lowercase serial isn't taken for a second, unconfigured one.
        let serial = rawSerial.uppercased()
        // Announcements are unauthenticated. Do not follow a LOCATION redirect. The
        // certificate still has to match this serial before the client sends a code.
        guard PrinterConfig.isSerial(serial), LAN.isAddress(sender) else { return nil }
        let name = headers["devname.bambu.com"].map { String($0.prefix(80)) } ?? serial
        return DiscoveredPrinter(serial: serial, host: sender, name: name,
                                 modelCode: headers["devmodel.bambu.com"] ?? "", firmware: headers["devversion.bambu.com"],
                                 connectMode: headers["devconnect.bambu.com"], lastSeen: Date())
    }
}
