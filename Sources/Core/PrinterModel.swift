import Foundation

/// What a Bambu Lab model has, so the app shows only what the printer can report.
///
/// From the printer profiles Bambu Lab publishes with Bambu Studio: `resources/printers/<model>.json`
/// (`support_chamber`, `support_chamber_temp_display`, `support_chamber_temp_edit_range`, `support_aux_fan`,
/// `support_chamber_fan`, `support_ams_humidity`, `nozzle_temp_range`, `bed_temp_range`, the tool heads) and
/// `resources/profiles/BBL/machine/<name> 0.4 nozzle.json` (`printable_area`, `printable_height`).
struct PrinterModel: Equatable, Sendable {
    /// Bambu's model id, as SSDP and Bambu Studio name it ("N7").
    var code: String
    /// "P2S", "H2D"…
    var name: String
    /// The first three characters of its serial numbers.
    var serialPrefix: String
    /// A closed chamber with a door.
    var isEnclosed: Bool
    /// Reports a chamber temperature worth showing (the P1S has a chamber but no sensor).
    var hasChamberSensor: Bool
    /// Highest chamber temperature it can heat to; nil without active chamber heating.
    var chamberHeaterMax: Int?
    var hasAuxFan: Bool
    var hasChamberFan: Bool
    /// A switchable light (`chamber_light` in the report: the chamber bar, or the camera LED on the A series).
    var hasChamberLight: Bool { true }
    /// The AMS reports humidity (not the AMS Lite of the A series).
    var hasAMSHumidity: Bool
    /// Default to AMS Lite when the A series omits the unit type.
    var usesAMSLite: Bool
    /// Two tool heads (H2D, H2C, X2D). The H3C and P3C have one, fed from a rack of nozzles.
    var nozzleCount: Int
    var nozzleMax: Int
    var bedMax: Int
    /// Width × depth × height in millimetres.
    var buildVolume: (x: Int, y: Int, z: Int)
    var hasLidar: Bool
    /// Takes the laser and cutting modules (H2 family).
    var hasLaserModule: Bool
    /// Where it keeps print files and recordings. The report's `sdcard` flag means this media on every model.
    var storage: StorageMedia { Self.usbStorage.contains(code) ? .usbDrive : .sdCard }

    static func == (a: PrinterModel, b: PrinterModel) -> Bool { a.code == b.code }

    var buildVolumeText: String { "\(buildVolume.x) × \(buildVolume.y) × \(buildVolume.z) mm" }

    var chamberText: String {
        if let max = chamberHeaterMax { return String(localized: "Heated, up to \(max) °C") }
        if hasChamberSensor { return String(localized: "Enclosed, with temperature sensor") }
        return isEnclosed ? String(localized: "Enclosed") : String(localized: "Open frame")
    }

    var filamentSystemsText: String { usesAMSLite ? "AMS Lite" : "AMS, AMS 2 Pro, AMS HT" }

    // MARK: - Catalog

    private static let usbStorage: Set<String> = ["N7", "O1D"]

    static let all: [PrinterModel] = [
        .init(code: "N7", name: "P2S", serialPrefix: "22E", isEnclosed: true, hasChamberSensor: true,
              chamberHeaterMax: nil, hasAuxFan: true, hasChamberFan: true, hasAMSHumidity: true, usesAMSLite: false,
              nozzleCount: 1, nozzleMax: 300, bedMax: 110, buildVolume: (256, 256, 256), hasLidar: false, hasLaserModule: false),
        .init(code: "O1D", name: "H2D", serialPrefix: "094", isEnclosed: true, hasChamberSensor: true,
              chamberHeaterMax: 65, hasAuxFan: true, hasChamberFan: true, hasAMSHumidity: true, usesAMSLite: false,
              nozzleCount: 2, nozzleMax: 350, bedMax: 120, buildVolume: (350, 320, 325), hasLidar: false, hasLaserModule: true),
        .init(code: "N1", name: "A1 mini", serialPrefix: "030", isEnclosed: false, hasChamberSensor: false,
              chamberHeaterMax: nil, hasAuxFan: false, hasChamberFan: false, hasAMSHumidity: false, usesAMSLite: true,
              nozzleCount: 1, nozzleMax: 300, bedMax: 80, buildVolume: (180, 180, 180), hasLidar: false, hasLaserModule: false),
    ]

    private static let aliases = ["N7-V2": "N7", "O1D-V2": "O1D", "A12": "N1", "A04": "N1"]

    /// Resolve the model from the serial prefix first, then the model code.
    static func find(code: String, serial: String = "") -> PrinterModel? {
        let prefix = serial.prefix(3).uppercased()
        if !prefix.isEmpty, let match = all.first(where: { $0.serialPrefix == prefix }) { return match }
        let upper = code.uppercased()
        let id = aliases[upper] ?? upper
        return all.first { $0.code == id }
    }

    /// By display name ("P2S", "H2D") or model id; what Bambu Studio reports.
    static func named(_ name: String?) -> PrinterModel? {
        guard let name, !name.isEmpty else { return nil }
        return all.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? find(code: name)
    }

    static func name(for code: String, serial: String = "") -> String {
        find(code: code, serial: serial)?.name ?? String(localized: "Bambu Lab printer")
    }
}

/// The removable media a printer stores files on.
enum StorageMedia: Sendable {
    case sdCard, usbDrive

    var symbol: String { self == .usbDrive ? "mediastick" : "sdcard" }
}

extension StorageMedia? {
    /// The Storage row: what's in the slot, named for the model's media; neutral when the model is unknown.
    func describe(inserted: Bool?) -> String {
        guard let inserted else { return "—" }
        switch self {
        case .sdCard: return inserted ? String(localized: "SD card inserted") : String(localized: "No SD card")
        case .usbDrive: return inserted ? String(localized: "USB drive inserted") : String(localized: "No USB drive")
        case nil: return inserted ? String(localized: "Inserted", comment: "Storage media") : String(localized: "Not inserted", comment: "Storage media")
        }
    }

    var symbol: String { self?.symbol ?? "externaldrive" }
}

extension PrinterStatus {
    /// Drops readings the model has no sensor or fan for. Some firmware reports placeholders there (a P1S sends
    /// a chamber temperature without a sensor, an A1 sends fan fields it doesn't have).
    mutating func fit(to model: PrinterModel?) {
        guard let model else { return }
        if !model.hasChamberSensor { chamber = nil; chamberTarget = nil }
        if model.chamberHeaterMax == nil { chamberTarget = nil }
        if !model.hasAuxFan { auxFan = nil; leftAuxFan = nil }
        if !model.hasChamberFan { exhaustFan = nil; circulationFan = nil }
        if !model.isEnclosed { doorOpen = nil }
        if !model.hasChamberLight { chamberLightOn = nil }
        if !model.hasChamberLight || model.code != "O1D" { chamberLight2On = nil }
        if model.nozzleCount < 2 { secondNozzle = nil; leftNozzleInUse = nil }
        if !model.hasAMSHumidity {
            for i in ams.indices where ams[i].kind == .lite { ams[i].humidity = nil; ams[i].humidityLevel = nil }
        }
    }
}
