import AppKit
import Observation
import Security

@MainActor @Observable
final class PrinterNode {
    enum SavedCodeIssue {
        case unavailable, missing
    }

    let slot: Slot
    private(set) var config: PrinterConfig?
    private(set) var savedCodeIssue: SavedCodeIssue?
    private(set) var phase: PrinterConnection.Phase = .idle
    private(set) var monitor = JobMonitor(serial: "")
    private(set) var cloud = false {
        didSet {
            if cloud, case .speed? = pending { endRequest() }
            if let config { defaults.set(cloud, forKey: "cloud." + config.serial) }
        }
    }
    private(set) var pending: PrinterAction?
    private(set) var lastReport: Date?
    var notice: String?

    @ObservationIgnored var onUpdate: (([AlertKind]) -> Void)?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private let connection = PrinterConnection()
    @ObservationIgnored private let camera = CameraWindow()
    @ObservationIgnored private var moving = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let readSilently: @MainActor (String) throws -> String

    init(_ slot: Slot, defaults: UserDefaults = .standard,
         readSilently: @escaping @MainActor (String) throws -> String = { try Credentials.readSilently($0) }) {
        self.slot = slot
        self.defaults = defaults
        self.readSilently = readSilently
        connection.onPhase = { [weak self] phase in self?.transition(to: phase) }
        connection.onStatus = { [weak self] status, _ in self?.receive(status) }
        connection.onHeartbeat = { [weak self] in
            guard let self else { return }
            if Date().timeIntervalSince(self.lastReport ?? .distantPast) > 5 { self.lastReport = Date() }
        }
        connection.onAck = { [weak self] _, success, reason in
            guard let self, !success, self.pending != nil else { return }
            self.endRequest()
            self.notice = reason ?? "The printer declined the request. Check its screen."
        }
    }

    var status: PrinterStatus? { phase == .online ? monitor.status : nil }
    private var key: String { "printer." + slot.rawValue }
    var linkTitle: String {
        if let savedCodeIssue { return savedCodeIssue == .missing ? "Needs code" : "Needs access" }
        switch phase {
        case .idle: return config == nil ? "Set up" : "Offline"
        case .connecting: return "Connecting"
        case .online: return "Connected"
        case .unauthorized: return "Code rejected"
        case .certificate: return "Identity mismatch"
        case .offline: return "Offline"
        case .localNetworkDenied: return "No LAN access"
        }
    }

    var linkDetail: String {
        if savedCodeIssue == .missing { return "Enter the printer’s access code in Settings → Printers." }
        if savedCodeIssue == .unavailable { return "To use the saved code, click Connect in Settings → Printers." }
        switch phase {
        case .idle: return config == nil ? "Connect over your local network." : "Check the saved access code."
        case .connecting: return "Waiting for a live report…"
        case .online: return "Receiving live reports"
        case .unauthorized: return "Check the access code on the printer’s Network screen."
        case .certificate(let reason): return "Couldn’t verify this printer. \(reason)"
        case .offline(let reason): return "\(reason) Retrying automatically."
        case .localNetworkDenied: return "Allow Local Network access in System Settings → Privacy & Security."
        }
    }

    private func transition(to next: PrinterConnection.Phase) {
        phase = next
        if next != .online {
            let events = monitor.disconnect()
            camera.close()
            endRequest()
            lastReport = nil
            // Sleep and deliberate reconfiguration are not network outages.
            onUpdate?(next == .idle ? [] : events)
        }
    }

    private func receive(_ report: PrinterStatus) {
        guard phase == .online, let config else { return }
        var valid = report
        valid.fit(to: config.model)
        let previousTarget = monitor.target
        let events = monitor.update(valid)
        if case .speed? = pending, previousTarget != monitor.target || !valid.allowsSpeedControl(cloud: cloud) {
            endRequest()
        } else if let pending, pending.confirmed(by: valid) {
            endRequest()
        }
        if valid.liveViewEnabled == false { camera.close() }
        onUpdate?(events)
    }

    func restore() {
        guard let data = defaults.data(forKey: key),
              let saved = try? JSONDecoder().decode(PrinterConfig.self, from: data),
              slot.accepts(saved.serial), LAN.isAddress(saved.host), saved.modelCode == slot.code else { return }
        config = saved
        cloud = defaults.bool(forKey: "cloud." + saved.serial)
        refresh()
    }

    func refresh() {
        guard let config else { return }
        notice = nil
        if connection.sessionCode(for: config.serial) != nil {
            connection.refresh()
            return
        }
        do {
            start(config, code: try readSilently(config.serial), cloud: cloud)
        } catch let error as Credentials.Failure where error.status == errSecItemNotFound || error.status == errSecDecode {
            savedCodeIssue = .missing
        } catch {
            // A locked Keychain or a new app signature must not open a dialog.
            savedCodeIssue = .unavailable
        }
    }

    func save(host: String, serial: String, code: String, cloud: Bool) throws {
        guard slot.accepts(serial), LAN.isAddress(host), config == nil || config?.serial == serial else {
            throw PairingFailure("This is a different printer. Check its model and IP address.")
        }
        let access = try code.isEmpty ? (connection.sessionCode(for: serial) ?? Credentials.readForConnect(serial)) : code
        guard !access.isEmpty, access.utf8.count <= 128 else { throw PairingFailure("Check your printer access code.") }
        if !code.isEmpty { try Credentials.save(access, for: serial) }
        let saved = PrinterConfig(host: host, serial: serial, name: slot.rawValue, modelCode: slot.code)
        start(saved, code: access, cloud: cloud)
    }

    private func start(_ saved: PrinterConfig, code: String, cloud: Bool) {
        endRequest()
        camera.close()
        connection.stop()
        notice = nil
        savedCodeIssue = nil
        config = saved
        self.cloud = cloud
        monitor = JobMonitor(serial: saved.serial)
        defaults.set(try? JSONEncoder().encode(saved), forKey: key)
        connection.start(saved, accessCode: code)
    }

    func forget() throws {
        guard let config else { return }
        try Credentials.forget(config.serial)
        connection.stop()
        camera.close()
        endRequest()
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: "cloud." + config.serial)
        self.config = nil
        savedCodeIssue = nil
        notice = nil
        cloud = false
        monitor = JobMonitor(serial: "")
        onUpdate?([])
    }

    /// An announcement may suggest an address but can never authorize controls or
    /// redirect the Keychain code. Verify the same signed serial first.
    func announced(_ printer: DiscoveredPrinter) {
        guard var saved = config, saved.serial == printer.serial else { return }
        if saved.host == printer.host {
            if let mode = printer.connectMode?.lowercased(), mode == "cloud" || mode == "lan" {
                cloud = mode == "cloud"
            }
            return
        }
        guard !moving, phase != .online, phase != .unauthorized,
              LAN.isAddress(printer.host) else { return }
        moving = true
        Task {
            defer { moving = false }
            let answer = await PrinterIdentity.serial(host: printer.host)
            guard case .success(let serial) = answer, serial == saved.serial, config == saved,
                  phase != .online, phase != .unauthorized else { return }
            saved.host = printer.host
            let useCloud = printer.connectMode?.lowercased() == "cloud" || cloud
            guard let access = connection.sessionCode(for: serial) else {
                // Keep the verified address for Connect. Discovery never reads Keychain.
                config = saved
                cloud = useCloud
                defaults.set(try? JSONEncoder().encode(saved), forKey: key)
                return
            }
            start(saved, code: access, cloud: useCloud)
        }
    }

    func openCamera() {
        guard let config, status?.liveViewEnabled != false, status != nil,
              let access = connection.sessionCode(for: config.serial) else { return }
        camera.show(config: config, accessCode: access)
    }

    /// A button owns one node and captures its target at render time. Stop must
    /// also survive an explicit, cancel-by-default confirmation for that same job.
    func request(_ action: PrinterAction, target: Target) {
        guard permits(action, target) else { return }
        if action == .stop {
            let dialog = NSAlert()
            dialog.alertStyle = .warning
            dialog.messageText = "Stop the print on \(slot.rawValue)?"
            dialog.informativeText = "You can’t resume a stopped print."
            dialog.addButton(withTitle: "Cancel").keyEquivalent = "\r"
            dialog.addButton(withTitle: "Stop Print").hasDestructiveAction = true
            guard dialog.runModal() == .alertSecondButtonReturn else { return }
            // Apply reports that arrived while the modal dialog was on screen first.
            DispatchQueue.main.async { [weak self] in self?.send(action, to: target) }
            return
        }
        send(action, to: target)
    }

    private func send(_ action: PrinterAction, to target: Target) {
        guard permits(action, target) else {
            notice = "The job or connection changed. No command was sent."
            return
        }
        notice = nil
        pending = action
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self, self.pending == action else { return }
            self.endRequest()
            if case .speed = action {
                self.notice = "Speed change unconfirmed. Refreshing the printer’s status."
                self.connection.refresh()
            } else if case .lights = action {
                self.notice = "Lighting change unconfirmed. Refreshing the printer’s status."
                self.connection.refresh()
            } else {
                self.notice = "No confirmation from the printer. Check its screen before trying again."
            }
        }
        connection.send(action)
    }

    private func permits(_ action: PrinterAction, _ target: Target) -> Bool {
        phase == .online && pending == nil && config?.serial == target.serial &&
            monitor.permits(action, for: target, cloud: cloud)
    }

    private func endRequest() {
        timeout?.cancel()
        timeout = nil
        pending = nil
    }
}

struct PairingFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
