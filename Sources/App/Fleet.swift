import AppKit
import Observation

@MainActor @Observable
final class Fleet {
    let printers = Slot.allCases.map { PrinterNode($0) }
    let alerts = Alerts()
    let updates = SoftwareUpdates()
    private(set) var found: [String: DiscoveredPrinter] = [:]
    private(set) var blocked = false
    var settingsPage = SettingsPage.printers
    var selection = Slot.p2s
    private let visibilityDefaults: UserDefaults
    var dropdownPrinters: MenuPrinterSelection {
        didSet { dropdownPrinters.save(to: visibilityDefaults) }
    }
    var menuPrinters: MenuPrinterSelection {
        didSet {
            menuPrinters.save(to: visibilityDefaults)
            menuChanged?()
        }
    }

    init(visibilityDefaults: UserDefaults = .standard) {
        self.visibilityDefaults = visibilityDefaults
        dropdownPrinters = MenuPrinterSelection(defaults: visibilityDefaults, location: .dropdown)
        menuPrinters = MenuPrinterSelection(defaults: visibilityDefaults)
    }

    var menuInfo = MenuInfo(rawValue: UserDefaults.standard.string(forKey: "menuInfo") ?? "") ?? .percent {
        didSet {
            UserDefaults.standard.set(menuInfo.rawValue, forKey: "menuInfo")
            menuChanged?()
        }
    }
    var showNames = UserDefaults.standard.object(forKey: "menuNames") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showNames, forKey: "menuNames")
            menuChanged?()
        }
    }

    @ObservationIgnored private let discovery = PrinterDiscovery()
    @ObservationIgnored var menuChanged: (() -> Void)?
    @ObservationIgnored var showSettings: (() -> Void)?

    /// Only the card list is filtered. Connections and notifications always use the full fleet.
    var dashboardPrinters: [PrinterNode] {
        printers.filter { dropdownPrinters[$0.slot] }
    }

    var menu: MenuSummary {
        let paired = printers.filter { $0.config != nil }.map { ($0.slot, $0.status) }
        return MenuSummary(paired: paired, selection: menuPrinters, info: menuInfo, names: showNames)
    }

    func start() {
        alerts.start()
        for node in printers {
            node.onUpdate = { [weak self, weak node] events in
                guard let self, let node else { return }
                self.menuChanged?()
                self.alerts.post(events, slot: node.slot, status: node.status)
            }
            node.restore()
        }
        discovery.onBlocked = { [weak self] in self?.blocked = $0 }
        discovery.onFound = { [weak self] printer in
            guard let self, let node = self.printers.first(where: { $0.slot.accepts(printer.serial) }) else { return }
            self.found = self.found.filter { Date().timeIntervalSince($0.value.lastSeen) < 100 }
            self.found[printer.serial] = printer
            node.announced(printer)
        }
        discovery.start()
        menuChanged?()
    }

    func search() {
        found = found.filter { Date().timeIntervalSince($0.value.lastSeen) < 100 }
        discovery.search()
    }

    func checkForUpdates() {
        settingsPage = .updates
        showSettings?()
        updates.check()
    }

    func edit(_ slot: Slot) {
        settingsPage = .printers
        selection = slot
        showSettings?()
    }

    func connect(_ node: PrinterNode, host: String, expected: String?, code: String) async throws {
        guard LAN.isAddress(host) else { throw PairingFailure("Enter the printer’s local IPv4 address.") }
        let answer = await PrinterIdentity.serial(host: host)
        try Task.checkCancellation()
        switch answer {
        case .failure(let failure): throw PairingFailure(failure.message)
        case .success(let serial):
            guard node.slot.accepts(serial) else {
                throw PairingFailure("The certificate at this address doesn’t identify a \(node.slot.rawValue).")
            }
            if let expected, expected != serial {
                throw PairingFailure("The certificate and selected printer don’t match. Check the IP address.")
            }
            if let saved = node.config, saved.serial != serial {
                throw PairingFailure("Forget the previous \(node.slot.rawValue) before pairing a replacement.")
            }
            let observed = found[serial]
            let cloud = node.cloud || (observed?.host == host && observed?.connectMode?.lowercased() == "cloud")
            try node.save(host: host, serial: serial, code: code, cloud: cloud)
            alerts.request()
        }
    }

    func openStudio() {
        let workspace = NSWorkspace.shared
        let paths = ["/Applications/BambuStudio.app", "/Applications/Bambu Studio.app",
                     NSString(string: "~/Applications/BambuStudio.app").expandingTildeInPath,
                     NSString(string: "~/Applications/Bambu Studio.app").expandingTildeInPath]
        // Resolve the installed application without sending a document or a print URL.
        let known = paths.first(where: { FileManager.default.fileExists(atPath: $0) })
        let registered = URL(string: "bambustudioopen://").flatMap { workspace.urlForApplication(toOpen: $0) }
        if let url = known.map({ URL(fileURLWithPath: $0) }) ?? registered,
           workspace.open(url) { return }
        let alert = NSAlert()
        alert.messageText = "Bambu Studio wasn’t found"
        alert.informativeText = "Install Bambu Studio in Applications to open it here."
        alert.runModal()
    }
}
