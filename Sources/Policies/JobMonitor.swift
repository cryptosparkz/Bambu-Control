import Foundation

enum AlertKind: String, CaseIterable, Identifiable {
    case completed, failed, paused, runout, error, disconnected, tenMinutes
    var id: Self { self }
    var key: String { "notify." + rawValue }
    var label: String {
        switch self {
        case .completed: "Print completed"
        case .failed: "Print failed"
        case .paused: "Print paused"
        case .runout: "Filament runout"
        case .error: "Printer error"
        case .disconnected: "Printer disconnected"
        case .tenMinutes: "10 minutes remaining"
        }
    }
}

/// Lifecycle for exactly one printer. A gap invalidates the last report, including
/// any confirmation dialog attached to that job. No print data goes to disk.
struct JobMonitor {
    let serial: String
    private(set) var status: PrinterStatus?
    private var generation = UUID()
    private var announcedTen = false

    init(serial: String) { self.serial = serial }

    var target: Target { Target(serial: serial, generation: generation) }

    func permits(_ action: PrinterAction, for requested: Target, cloud: Bool) -> Bool {
        guard requested == target, let status else { return false }
        return action.allowed(by: status, cloud: cloud)
    }

    mutating func disconnect() -> [AlertKind] {
        let wasOnline = status != nil
        status = nil
        generation = UUID()
        return wasOnline ? [.disconnected] : []
    }

    private func newJob(_ current: PrinterStatus, after previous: PrinterStatus) -> Bool {
        if current.state.isActive != previous.state.isActive { return true }
        guard current.state.isActive else { return false }
        if previous.taskID != current.taskID || previous.startedAt != current.startedAt { return true }
        if previous.fileName != current.fileName || previous.jobName != current.jobName { return true }
        if previous.hasProgress && current.hasProgress && previous.progress > current.progress + 5 { return true }
        return previous.hasLayer && current.hasLayer && previous.layer > current.layer + 1
    }

    mutating func update(_ current: PrinterStatus) -> [AlertKind] {
        let previous = status
        status = current
        let changedJob = previous.map { newJob(current, after: $0) } ?? true
        if changedJob {
            generation = UUID()
            // A baseline already in the last ten minutes is not a threshold crossing.
            announcedTen = current.hasRemainingTime && (1...10).contains(current.remainingMinutes)
        }
        guard let previous else { return [] }
        var events = [AlertKind]()
        if previous.state.isActive && !current.canceled {
            if current.state == .finished { events.append(.completed) }
            if current.state == .failed { events.append(.failed) }
        }
        if current.state == .paused && previous.state != .paused { events.append(.paused) }
        if current.filamentRunout && !previous.filamentRunout { events.append(.runout) }

        let known = Set(previous.issues.filter { $0.severity <= .serious }.map(\.id))
        if current.issues.contains(where: { $0.severity <= .serious && !known.contains($0.id) }) {
            events.append(.error)
        }
        if !changedJob, current.state.isActive, !announcedTen, previous.hasRemainingTime,
           previous.remainingMinutes > 10, current.hasRemainingTime, (1...10).contains(current.remainingMinutes) {
            events.append(.tenMinutes)
            announcedTen = true
        }
        return events
    }
}
