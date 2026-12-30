import Foundation

enum MenuInfo: String, CaseIterable, Identifiable {
    // Keep existing stored values so upgrades add finish times to percentage views.
    case percent = "Percentage", percentOnly = "Percentage only", time = "Time left", both = "Both", icon = "Icon only"
    var id: Self { self }

    var title: String {
        switch self {
        case .percent: return "Percentage & finish time"
        case .both: return "Percentage, finish & time left"
        default: return rawValue
        }
    }
}

/// Store only opt-outs, so existing installations and new printer models start visible.
struct MenuPrinterSelection {
    enum Location: String {
        case menuBar = "hiddenMenuPrinters"
        case dropdown = "hiddenDropdownPrinters"
    }

    private let location: Location
    private var hidden: Set<Slot>

    init(defaults: UserDefaults, location: Location = .menuBar) {
        self.location = location
        let names = defaults.stringArray(forKey: location.rawValue) ?? []
        hidden = Set(names.compactMap(Slot.init(rawValue:)))
    }

    var visibleSlots: [Slot] { Slot.allCases.filter { self[$0] } }

    mutating func showAll() { hidden.removeAll() }

    subscript(slot: Slot) -> Bool {
        get { !hidden.contains(slot) }
        set {
            if newValue { hidden.remove(slot) }
            else { hidden.insert(slot) }
        }
    }

    func save(to defaults: UserDefaults) {
        defaults.set(hidden.map(\.rawValue).sorted(), forKey: location.rawValue)
    }
}

struct MenuSummary: Equatable {
    let state: JobState?
    let fraction: Double
    let alert: Bool
    let offline: Bool
    let title: String

    /// Keep selected printers with no current report for the offline indicator.
    /// Hiding every printer leaves a neutral, clickable menu icon.
    init(paired: [(Slot, PrinterStatus?)], selection: MenuPrinterSelection,
         info: MenuInfo, names: Bool, now: Date = .now) {
        let visible = paired.filter { selection[$0.0] }
        let reports = visible.compactMap { slot, status in status.map { (slot, $0) } }
        self.init(reports: reports, configured: !visible.isEmpty, info: info, names: names, now: now)
    }

    init(reports: [(Slot, PrinterStatus)], configured: Bool, info: MenuInfo, names: Bool, now: Date = .now) {
        let active = reports.filter { $0.1.state.isActive }
        let focus = active.first(where: { $0.1.state == .paused }) ?? active.first ?? reports.first
        let status = focus?.1
        state = status?.canceled == true ? .idle : status?.state
        fraction = status?.hasProgress == true ? Double(status?.progress ?? 0) / 100 : 0
        alert = reports.contains { $0.1.hasAlert }
        offline = configured && reports.isEmpty
        title = active.compactMap { slot, report -> String? in
            var parts: [String] = []
            if info == .icon { return nil }
            if info != .time, report.hasProgress {
                parts.append("\(report.progress)%")
                if info != .percentOnly, let end = report.estimatedEnd {
                    parts.append("→ \(Format.finish(end, now: now, compact: true))")
                }
            }
            if info == .time || info == .both, report.hasRemainingTime {
                parts.append(Format.duration(minutes: report.remainingMinutes))
            }
            guard !parts.isEmpty else { return nil }
            if names { parts.insert(slot.rawValue, at: 0) }
            return parts.joined(separator: " ")
        }.joined(separator: "  ·  ")
    }
}

extension AlertKind {
    /// The notification title already identifies the printer and event.
    func notificationBody(for status: PrinterStatus?) -> String {
        switch self {
        case .completed: return ""
        case .disconnected: return "Waiting for the printer to reconnect."
        case .failed, .error: return status?.mostSevereIssue?.message ?? "Check the printer."
        case .runout: return "Check the filament path and the printer screen."
        case .paused: return status?.pauseReason ?? ""
        case .tenMinutes:
            guard let status, status.hasRemainingTime else { return "" }
            return "About \(Format.duration(minutes: status.remainingMinutes)) left."
        }
    }
}

extension PrinterStatus {
    var hasAlert: Bool {
        (state == .failed && !canceled) || (mostSevereIssue?.severity ?? .info) <= .serious
    }

    var heating: Bool {
        state.isActive && state != .paused && [2, 7, 49, 54, 58, 63, 64].contains(stageID ?? -1)
    }

    var headline: String {
        if hasAlert { return state == .failed ? "Failed" : "Error" }
        if heating { return "Heating" }
        if state == .idle { return "Idle" }
        return stateTitle
    }

    var cardHint: String? {
        switch state {
        case .unknown: return "Waiting for printer state"
        case .idle: return hasAlert ? "Check printer" : "Ready to print"
        default: return nil
        }
    }

    var layerText: String {
        guard hasLayer else { return "—" }
        return hasTotalLayers && totalLayers > 0 ? "\(layer) / \(totalLayers)" : "\(layer)"
    }
}
