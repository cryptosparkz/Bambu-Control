import Foundation

enum LAN {
    /// Accept only unambiguous, local IPv4 literals. No DNS, URLs or provisioned ports.
    static func isAddress(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let bytes = parts.compactMap { UInt8($0) }
        guard bytes.count == 4, bytes.map({ String($0) }).joined(separator: ".") == host else { return false }
        switch (bytes[0], bytes[1]) {
        case (10, _), (172, 16...31), (192, 168), (169, 254): return true
        default: return false
        }
    }
}

enum Slot: String, CaseIterable, Identifiable, Codable {
    case p2s = "P2S", h2d = "H2D", a1Mini = "A1 mini"

    var id: Self { self }
    var code: String {
        switch self {
        case .p2s: return "N7"
        case .h2d: return "O1D"
        case .a1Mini: return "N1"
        }
    }

    /// The certificate's serial identifies the model independently of any SSDP claims.
    func accepts(_ serial: String) -> Bool {
        PrinterConfig.isSerial(serial) && PrinterModel.find(code: "", serial: serial)?.code == code
    }
}

/// Snapshot taken when one printer's Light button is drawn. A partially lit
/// chamber counts as on. Never address an LED absent from the report.
struct ChamberLights: Equatable {
    let primary: Bool?
    let secondary: Bool?

    init?(_ status: PrinterStatus) {
        primary = status.chamberLightOn
        secondary = status.chamberLight2On
        guard primary != nil || secondary != nil else { return nil }
    }

    var isOn: Bool { primary == true || secondary == true }
    var desired: Bool { !isOn }
    var hasBoth: Bool { primary != nil && secondary != nil }

    func confirmed(by status: PrinterStatus) -> Bool {
        (primary == nil || status.chamberLightOn == desired) &&
        (secondary == nil || status.chamberLight2On == desired)
    }
}

extension PrinterStatus {
    func allowsPrintControls(cloud: Bool) -> Bool {
        !cloud && controlPolicyReported && !controlsLocked && is3DPrint && state.isActive
    }

    func allowsSpeedControl(cloud: Bool) -> Bool {
        allowsPrintControls(cloud: cloud) && state == .printing && hasSpeed
    }
}

enum PrinterAction: Equatable {
    case pause, resume, stop, speed(SpeedLevel), lights(ChamberLights)

    func allowed(by status: PrinterStatus, cloud: Bool = false) -> Bool {
        if case .lights(let snapshot) = self { return snapshot == ChamberLights(status) }
        guard status.allowsPrintControls(cloud: cloud) else { return false }
        switch self {
        case .pause: return status.state == .printing || status.state == .preparing
        case .resume: return status.state == .paused && status.mostSevereIssue?.severity != .fatal
        case .stop: return true
        case .speed(let value): return status.allowsSpeedControl(cloud: cloud) && status.speed != value
        case .lights: return false
        }
    }

    /// Only use a change in telemetry as evidence that a command took effect.
    func confirmed(by status: PrinterStatus) -> Bool {
        switch self {
        case .pause: return status.state == .paused
        case .resume: return status.state == .printing || status.state == .preparing
        case .stop: return status.state == .idle || status.state == .failed || status.state == .finished
        case .speed(let value): return status.is3DPrint && status.state == .printing && status.hasSpeed && status.speed == value
        case .lights(let snapshot): return snapshot.confirmed(by: status)
        }
    }
}

/// Invalidate an open control or confirmation when a session or job changes.
struct Target: Equatable {
    let serial: String
    let generation: UUID
}
