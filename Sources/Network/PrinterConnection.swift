import AppKit
import Foundation

/// Keeps one MQTT session to the printer alive: connects, re-requests a full report, merges the deltas
/// into a status, and reconnects with back-off when the printer drops off the network or the Mac sleeps.
@MainActor
final class PrinterConnection {
    enum Phase: Equatable {
        case idle
        case connecting
        case online
        case offline(String)
        case unauthorized
        case certificate(String)
        /// macOS keeps Bambu Control off the local network; retried, so it reconnects once access is turned on.
        case localNetworkDenied
    }

    var onPhase: ((Phase) -> Void)?
    var onStatus: ((PrinterStatus, ReportDocument) -> Void)?
    /// Any status report from this printer, changed or not.
    var onHeartbeat: (() -> Void)?
    /// A command acknowledgement: command name, success, reason.
    var onAck: ((String, Bool, String?) -> Void)?

    private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { onPhase?(phase) } }
    }

    private var config: PrinterConfig?
    private var accessCode = ""
    private var client: MQTTClient?
    private var document = ReportDocument()
    private var lastStatus: PrinterStatus?
    private var lastMessage = Date.distantPast
    private var lastPushall = Date.distantPast
    private var attempt = 0
    private var retry: Timer?
    private var watchdog: Timer?
    private var sequence = Int.random(in: 100_000...999_999)
    private var pending: [Int: Date] = [:]
    private let center = NSWorkspace.shared.notificationCenter
    private var observers: [NSObjectProtocol] = []

    init() {
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wake() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.suspend() }
        })
    }

    deinit {
        observers.forEach { center.removeObserver($0) }
        retry?.invalidate()
        watchdog?.invalidate()
        client?.disconnect()
    }

    /// Reuse the MQTT session's code across sleep and verified IP changes.
    /// A stopped session or a different printer must never supply a code.
    func sessionCode(for serial: String) -> String? {
        guard config?.serial == serial, !accessCode.isEmpty else { return nil }
        return accessCode
    }

    func start(_ config: PrinterConfig, accessCode: String) {
        stop()
        guard LAN.isAddress(config.host), PrinterConfig.isSerial(config.serial) else {
            phase = .offline("Check the local IP address and serial number.")
            return
        }
        guard !accessCode.isEmpty, accessCode.utf8.count <= 128 else {
            phase = .unauthorized
            return
        }
        self.config = config
        self.accessCode = accessCode
        attempt = 0
        open()
        watchdog = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHealth() }
        }
        if let watchdog {
            watchdog.tolerance = 1
            RunLoop.main.add(watchdog, forMode: .common)
        }
    }

    func stop() {
        retry?.invalidate()
        watchdog?.invalidate()
        retry = nil
        watchdog = nil
        closeClient()
        config = nil
        accessCode = ""
        phase = .idle
    }

    /// Asks for a full report now (after wake, or when the person clicks refresh).
    func refresh() {
        if phase == .online { requestFullReport() } else if config != nil { reconnectSoon(after: 0) }
    }

    // MARK: - Commands

    func send(_ action: PrinterAction) {
        guard config != nil, let client, phase == .online, let lastStatus else { return }
        guard Date().timeIntervalSince(lastMessage) < 60 else {
            onAck?("control", false, "Waiting for a fresh report. No command was sent.")
            requestFullReport()
            return
        }
        guard let payloads = PrinterRequest.encode(action, for: lastStatus, sequence: sequence) else {
            onAck?("control", false, "The printer's state changed. No command was sent.")
            return
        }
        // An H2D can acknowledge the bars independently and in either order.
        pending.removeAll()
        let deadline = Date().addingTimeInterval(10)
        for data in payloads {
            pending[sequence] = deadline
            sequence += 1
            client.publishRequest(data)
        }
    }

    // MARK: - Session

    private func open() {
        guard let config else { return }
        closeClient()
        phase = .connecting
        // The watchdog measures silence from here, so it doesn't cut off an attempt that's still connecting.
        lastMessage = Date()
        let client = MQTTClient(.init(printer: config, password: accessCode))
        client.onEvent = { [weak self, weak client] event in
            MainActor.assumeIsolated {
                guard let self, let client, client === self.client else { return }
                self.handle(event)
            }
        }
        self.client = client
        client.connect()
    }

    private func closeClient() {
        client?.onEvent = nil
        client?.disconnect()
        client = nil
        // Deltas from a new connection must never revive the previous job.
        lastStatus = nil
        document.reset()
        pending.removeAll()
    }

    private func handle(_ event: MQTTClient.Event) {
        guard config != nil else { return }
        switch event {
        case .connected:
            lastMessage = Date()
            client?.subscribeToReports()
            sendRaw(["info": ["sequence_id": "0", "command": "get_version"]])
            requestFullReport()
            // Stay "connecting" until the first report arrives, so a silent broker doesn't look online.
        case .message(let payload):
            guard let json = Self.decode(payload) else { return }
            if let ack = Self.commandAck(from: json),
               let deadline = pending.removeValue(forKey: ack.sequence), deadline >= Date() {
                onAck?(ack.command, ack.ok, ack.reason)
            }
            guard document.apply(json), document.print["gcode_state"] != nil else { return }
            lastMessage = Date()
            onHeartbeat?()
            if phase != .online {
                // Back-off resets only once the printer is really talking, not on a CONNACK alone.
                attempt = 0
                phase = .online
            }
            publishStatus()
        case .disconnected(let failure):
            closeClient()
            switch failure {
            case .refused(let code) where code == 4 || code == 5:
                // A wrong access code won't fix itself; wait for the person to change it.
                phase = .unauthorized
                return
            case .certificate(let reason):
                // A certificate that doesn't check out won't fix itself either; don't keep sending it the code.
                phase = .certificate(reason)
                return
            case .unreachable(let reason):
                phase = .offline(reason)
            case .localNetworkDenied:
                phase = .localNetworkDenied
            case .timedOut:
                phase = .offline(String(localized: "The printer stopped answering."))
            case .closed, .malformed, .refused:
                phase = .offline(String(localized: "The connection to the printer closed."))
            }
            scheduleReconnect()
        }
    }

    private func publishStatus() {
        var status = ReportParser.status(from: document, hms: HMSCatalog.shared, serial: config?.serial)
        if let last = lastStatus {
            // Keep the timestamp the remaining time was measured at, so the ETA doesn't drift between reports.
            var same = status
            same.updatedAt = last.updatedAt
            if same == last { return }
            let sameJob = status.taskID == last.taskID && status.startedAt == last.startedAt &&
                          status.fileName == last.fileName && status.jobName == last.jobName
            if sameJob, status.hasRemainingTime == last.hasRemainingTime,
               status.remainingMinutes == last.remainingMinutes, status.state == last.state {
                status.updatedAt = last.updatedAt
            }
            // A delta may announce a job before it supplies the job type or layers.
            if status.state.isActive, !last.state.isActive || !sameJob,
               Date().timeIntervalSince(lastPushall) > 5 {
                requestFullReport()
            }
        }
        lastStatus = status
        onStatus?(status, document)
    }

    private func requestFullReport() {
        lastPushall = Date()
        sendRaw(["pushing": ["sequence_id": "0", "command": "pushall"]])
    }

    private func sendRaw(_ message: [String: Any]) {
        guard config != nil, let client, let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        client.publishRequest(data)
    }

    private func checkHealth() {
        guard config != nil else { return }
        let silence = Date().timeIntervalSince(lastMessage)
        switch phase {
        case .online:
            if silence > 95 {
                timedOut()
            } else if (silence > 60 && Date().timeIntervalSince(lastPushall) > 30) ||
                        Date().timeIntervalSince(lastPushall) > 300 {
                requestFullReport()
            }
        case .connecting:
            if client != nil, silence > 25 { timedOut() }
        default:
            break
        }
    }

    private func timedOut() {
        closeClient()
        phase = .offline("The printer stopped sending updates.")
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        let delays: [TimeInterval] = [2, 4, 8, 15, 30]
        let delay = delays[min(attempt, delays.count - 1)]
        attempt += 1
        reconnectSoon(after: delay)
    }

    private func reconnectSoon(after delay: TimeInterval) {
        guard config != nil else { return }
        retry?.invalidate()
        retry = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.open() }
        }
        if let retry { RunLoop.main.add(retry, forMode: .common) }
    }

    private func suspend() {
        guard config != nil else { return }
        retry?.invalidate()
        closeClient()
        switch phase {
        case .unauthorized, .certificate: break
        default: phase = .idle
        }
    }

    private func wake() {
        if phase == .idle { reconnectSoon(after: 2) }
    }

    /// Extracts a command acknowledgement from either the `print` or `system` section of a printer report.
    static func commandAck(from json: [String: Any]) -> (sequence: Int, command: String, ok: Bool, reason: String?)? {
        for section in ["print", "system"] {
            guard let body = json[section] as? [String: Any],
                  let command = body["command"] as? String,
                  command != "push_status",
                  let sequence = (body["sequence_id"] as? Int) ?? Int(body["sequence_id"] as? String ?? ""),
                  let result = body["result"] as? String else { continue }
            return (sequence, command, result.lowercased() == "success", body["reason"] as? String)
        }
        return nil
    }

    /// Some firmware sends bytes that aren't valid UTF-8; fall back to Latin-1 rather than drop the report.
    private static func decode(_ data: Data) -> [String: Any]? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return json }
        guard let text = String(data: data, encoding: .isoLatin1), let utf8 = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: utf8) as? [String: Any]
    }
}
