import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UserNotifications

enum SettingsPage: String, CaseIterable, Identifiable {
    case printers = "Printers", general = "Menu Bar", alerts = "Notifications", updates = "Updates"
    var id: Self { self }
}

struct SettingsView: View {
    @Bindable var fleet: Fleet

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Settings", selection: $fleet.settingsPage) {
                ForEach(SettingsPage.allCases) { page in Text(page.rawValue).tag(page) }
            }.pickerStyle(.segmented).labelsHidden()
            switch fleet.settingsPage {
            case .printers:
                HStack(spacing: 8) {
                    ForEach(fleet.printers, id: \.slot) { node in
                        choose(node)
                    }
                }
                if let node = fleet.printers.first(where: { $0.slot == fleet.selection }) {
                    PairingView(fleet: fleet, node: node).id(node.slot)
                }
            case .general: GeneralSettings(fleet: fleet)
            case .alerts: NotificationSettings(fleet: fleet)
            case .updates: UpdateSettings(fleet: fleet)
            }
            Spacer(minLength: 0)
        }
        .padding(22).frame(width: 526, height: 514)
    }

    private func choose(_ node: PrinterNode) -> some View {
        let selected = fleet.selection == node.slot
        return Button { fleet.selection = node.slot } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(node.slot.rawValue).font(.headline)
                    Text(node.linkTitle).foregroundStyle(.secondary).font(.callout)
                }
                .lineLimit(1).minimumScaleFactor(0.86)
                Spacer(minLength: 2)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.green : Color.secondary)
            }
            .padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(selected ? Color.green : .primary.opacity(0.12), lineWidth: selected ? 1.6 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct PairingView: View {
    let fleet: Fleet
    let node: PrinterNode
    @State private var address = ""
    @State private var serial: String?
    @State private var code = ""
    @State private var failure: String?
    @State private var checking: Task<Void, Never>?
    @State private var confirmRemoval = false

    private var candidates: [DiscoveredPrinter] {
        fleet.found.values.filter { node.slot.accepts($0.serial) }.sorted { $0.serial < $1.serial }
    }

    private var host: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("Local connection").font(.headline)
                    Spacer()
                    Menu {
                        ForEach(candidates) { device in
                            Button("\(device.name) · \(device.host) · …\(device.serial.suffix(4))") {
                                address = device.host
                                serial = device.serial
                            }
                        }
                    } label: {
                        Text(candidates.isEmpty ? "No \(node.slot.rawValue) found" : "Choose nearby \(node.slot.rawValue)")
                    }
                    .fixedSize().disabled(candidates.isEmpty)
                    Button { fleet.search() } label: { Image(systemName: "arrow.clockwise") }
                        .help("Search the local network").accessibilityLabel("Search again")
                }
                Text(node.slot == .a1Mini
                     ? "Check the A1 mini’s Wi-Fi details for its IP address. Use the access code shown on the printer. Keep the current network mode."
                     : "Find the IP address and access code on the \(node.slot.rawValue) screen under Settings → Network. Keep the current network mode.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text("IP address")
                        TextField("Local IPv4 address", text: Binding(get: { address }, set: { value in
                            address = value
                            serial = nil
                        }))
                    }
                    GridRow {
                        Text("Access code")
                        SecureField(node.config == nil || node.savedCodeIssue == .missing
                                    ? "Enter on this Mac" : "Keep saved code", text: $code)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .disabled(checking != nil)

                if let config = node.config {
                    HStack {
                        Text("Serial ending \(config.serial.suffix(5))")
                        Spacer()
                        if let firmware = node.status?.firmware { Text("Firmware \(firmware)") }
                        if let date = node.lastReport {
                            Text("Last report \(date.formatted(date: .omitted, time: .standard))")
                        }
                    }.foregroundStyle(.secondary).font(.caption)
                }
                Label("Saved in your login Keychain after verifying the printer’s certificate.", systemImage: "lock.shield")
                    .font(.callout).foregroundStyle(.secondary)
                feedback
                HStack {
                    if node.config != nil {
                        Button("Forget Printer…", role: .destructive) { confirmRemoval = true }
                    }
                    Spacer()
                    if checking != nil { ProgressView().controlSize(.small) }
                    Button("Connect", action: connect)
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(host.isEmpty || (code.isEmpty && (node.config == nil || node.savedCodeIssue == .missing)))
                }.disabled(checking != nil)
            }.padding(.horizontal, 2).padding(.bottom, 6)
        }
        .onAppear { address = node.config?.host ?? "" }
        .onDisappear {
            checking?.cancel()
            checking = nil
            code = ""
        }
        .alert("Forget this \(node.slot.rawValue)?", isPresented: $confirmRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Forget", role: .destructive) {
                do {
                    try node.forget()
                    address = ""
                    serial = nil
                    code = ""
                    failure = nil
                } catch { failure = error.localizedDescription }
            }
        } message: {
            Text("This removes the saved address and Keychain code. Any print on the printer continues.")
        }
    }

    @ViewBuilder private var feedback: some View {
        if let error = failure ?? node.notice {
            Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        } else if node.savedCodeIssue == .unavailable && code.isEmpty {
            Text("Leave the code blank and click Connect to use the saved code. macOS may ask for permission.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if node.savedCodeIssue == .missing && code.isEmpty {
            Text("Enter the access code from your printer, then click Connect.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if fleet.blocked && node.status == nil {
            Text("Allow Bambu Control in System Settings → Privacy & Security → Local Network.")
                .foregroundStyle(.orange)
        } else if let report = node.status {
            HStack {
                StateBadge(status: report)
                if report.state.isActive, report.hasProgress {
                    ProgressLabel(report: report)
                    Text("· Layer \(report.layerText)")
                }
                Spacer()
            }.font(.callout)
        } else if node.config != nil {
            Text(node.linkDetail).foregroundStyle(.secondary)
        }
    }

    private func connect() {
        let ip = host
        let expected = serial
        let access = code
        failure = nil
        code = ""
        checking = Task { @MainActor in
            defer { checking = nil }
            do {
                try await fleet.connect(node, host: ip, expected: expected, code: access)
            } catch is CancellationError {
                return
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private struct GeneralSettings: View {
    @Bindable var fleet: Fleet
    @AppStorage("compact") var compact = false
    @State private var login = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                HStack(spacing: 18) {
                    Text("Show in dropdown")
                    Spacer(minLength: 0)
                    PrinterVisibilityToggles(selection: $fleet.dropdownPrinters)
                }
                .toggleStyle(.checkbox)
                HStack(spacing: 18) {
                    Text("Show in menu bar")
                    Spacer(minLength: 0)
                    PrinterVisibilityToggles(selection: $fleet.menuPrinters)
                }
                .toggleStyle(.checkbox)
            } header: {
                Text("Printers")
            } footer: {
                Text("These choices apply to this Mac. Hidden printers stay connected and can still send notifications.")
            }
            Section("Menu bar") {
                Picker("While printing", selection: $fleet.menuInfo) {
                    ForEach(MenuInfo.allCases) { item in Text(item.title).tag(item) }
                }
                Toggle("Include printer names", isOn: $fleet.showNames)
                    .disabled(fleet.menuInfo == .icon)
                Toggle("Compact dashboard", isOn: $compact)
            }
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(get: {
                    login == .enabled || login == .requiresApproval
                }, set: setLogin))
                if login == .requiresApproval {
                    Button("Review Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            Section("About") {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Bambu Control \(SoftwareUpdates.version)").font(.headline)
                        Text("Built locally with Bambu Bar").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Licenses…") {
                        if let url = Bundle.main.url(forResource: "Notices", withExtension: "txt") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = SMAppService.mainApp.status
        }
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch { self.error = error.localizedDescription }
        login = SMAppService.mainApp.status
    }
}

private struct NotificationSettings: View {
    let fleet: Fleet
    @State private var authorization: UNAuthorizationStatus = .notDetermined

    var body: some View {
        Form {
            Section("Events for all printers") {
                ForEach(AlertKind.allCases) { kind in EventToggle(kind: kind) }
            }
            if authorization == .notDetermined {
                Button("Allow Notifications…") { fleet.alerts.request() }
            } else if authorization == .denied {
                Text("Notifications are off in System Settings → Notifications → Bambu Control.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await reload() }
        }
    }

    private func reload() async {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorization = settings.authorizationStatus
    }
}

private struct EventToggle: View {
    let kind: AlertKind
    @AppStorage private var enabled: Bool

    init(kind: AlertKind) {
        self.kind = kind
        _enabled = AppStorage(wrappedValue: true, kind.key)
    }

    var body: some View { Toggle(kind.label, isOn: $enabled) }
}
