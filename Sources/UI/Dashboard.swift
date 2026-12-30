import AppKit
import SwiftUI

/// Include offline and unpaired models so a hidden card can always be restored.
struct PrinterVisibilityToggles: View {
    @Binding var selection: MenuPrinterSelection

    var body: some View {
        ForEach(Slot.allCases) { slot in
            Toggle(slot.rawValue, isOn: Binding(
                get: { selection[slot] },
                set: { selection[slot] = $0 }
            ))
        }
    }
}

struct Dashboard: View {
    @Bindable var fleet: Fleet
    /// Only the offscreen sizing pass omits the height.
    let height: CGFloat?
    @AppStorage("compact") private var compact = false

    @MainActor static func openingSize(fleet: Fleet, visibleHeight: CGFloat) -> CGSize {
        let probe = NSHostingView(rootView: Dashboard(fleet: fleet, height: nil))
        return DashboardLayout.openingSize(contentHeight: probe.fittingSize.height, visibleHeight: visibleHeight)
    }

    private var cards: some View {
        let visible = fleet.dashboardPrinters
        return VStack(spacing: 10) {
            if visible.isEmpty {
                VStack(spacing: 10) {
                    Text("No printers selected").font(.headline)
                    Text("Choose cards from the Printers menu above.")
                        .foregroundStyle(.secondary)
                    Button("Show All Printers") { fleet.dropdownPrinters.showAll() }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            }
            ForEach(visible, id: \.slot) { node in
                PrinterCard(node: node, compact: compact) { fleet.edit(node.slot) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 3)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Bambu Control").font(.system(size: 16, weight: .semibold))
                Spacer()
                Menu("Printers") {
                    PrinterVisibilityToggles(selection: $fleet.dropdownPrinters)
                    Divider()
                    Button("Show All Printers") { fleet.dropdownPrinters.showAll() }
                        .disabled(fleet.dropdownPrinters.visibleSlots.count == Slot.allCases.count)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Choose which printers appear in this dropdown")
                ToolButton(compact ? "Expand dashboard" : "Compact dashboard",
                           icon: compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left") {
                    compact.toggle()
                }
                ToolButton("Settings", icon: "gearshape") { fleet.showSettings?() }
            }
            .padding(.horizontal, 15).padding(.vertical, 10)

            if height == nil {
                cards.fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView(.vertical) { cards }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack {
                Button(action: fleet.openStudio) {
                    Label("Open Bambu Studio", systemImage: "arrow.up.forward.app")
                }
                Spacer()
                Button("Check for Updates", action: fleet.checkForUpdates)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
            .padding(.horizontal, 20).frame(height: 42)
        }
        .frame(width: DashboardLayout.width, height: height)
        .tint(Color.green)
    }
}

struct ToolButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    init(_ title: String, icon: String, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .frame(width: 25, height: 25).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        .help(title).accessibilityLabel(title)
    }
}

private struct CardSurface: ViewModifier {
    let corners = RoundedRectangle(cornerRadius: 18, style: .continuous)
    @Environment(\.accessibilityReduceTransparency) var opaque

    @ViewBuilder func body(content: Content) -> some View {
        if opaque {
            content.background(Color(nsColor: .controlBackgroundColor), in: corners)
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                content.glassEffect(.regular, in: corners)
            } else {
                frosted(content)
            }
            #else
            frosted(content)
            #endif
        }
    }

    private func frosted(_ content: Content) -> some View {
        content.background(.regularMaterial, in: corners)
            .overlay(corners.strokeBorder(.primary.opacity(0.085), lineWidth: 1))
    }
}

struct PrinterCard: View {
    let node: PrinterNode
    let compact: Bool
    let edit: () -> Void
    @State private var flipped = false
    @State private var showAMS = false

    private var expanded: Bool { compact == flipped }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let report = node.status {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 9) {
                        Text(node.slot.rawValue).font(.system(size: 17, weight: .bold))
                        StateBadge(status: report)
                        Spacer(minLength: 2)
                        if let lights = ChamberLights(report) {
                            ChamberLightButton(node: node, lights: lights, target: node.monitor.target)
                        }
                        ToolButton("Refresh \(node.slot.rawValue)", icon: "arrow.clockwise") { node.refresh() }
                        ToolButton(expanded ? "Collapse details" : "Show details",
                                   icon: expanded ? "chevron.up" : "chevron.down") {
                            flipped.toggle()
                        }
                    }
                    if let hint = report.cardHint {
                        Text(hint).font(.callout).foregroundStyle(.secondary)
                    }
                }
                if report.state.isActive {
                    let target = node.monitor.target
                    PrintProgress(report: report, compact: !expanded)
                        .contentShape(Rectangle())
                        .contextMenu {
                            if report.allowsSpeedControl(cloud: node.cloud) {
                                SpeedMenu(node: node, report: report, target: target)
                            }
                        }
                }
                if !report.issues.isEmpty {
                    IssueList(issues: report.issues)
                }
                if expanded {
                    Sensors(report: report, slot: node.slot)
                    if report.allowsPrintControls(cloud: node.cloud) {
                        ControlRow(node: node, report: report, target: node.monitor.target)
                    }
                    if !report.ams.isEmpty || report.externalSpool != nil {
                        Divider()
                        FilamentList(report: report, expanded: $showAMS)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Text(node.slot.rawValue).font(.system(size: 17, weight: .bold))
                            if node.config != nil {
                                Circle().fill(.gray).frame(width: 7, height: 7)
                                Text(node.linkTitle).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        Text(node.linkDetail).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if node.config != nil {
                        ToolButton("Refresh connection", icon: "arrow.clockwise") { node.refresh() }
                    }
                    Button(node.config == nil ? "Connect…" : "Edit…", action: edit)
                        .controlSize(.small)
                }
                .padding(.vertical, 3)
            }
            if let pending = node.pending {
                switch pending {
                case .lights: EmptyView() // The light button has its own activity indicator.
                default:
                    Label("Waiting for confirmation…", systemImage: "clock")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let note = node.notice {
                HStack {
                    Text(note).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    ToolButton("Dismiss", icon: "xmark") { node.notice = nil }
                }.foregroundStyle(.secondary)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardSurface())
        .onChange(of: compact) { _, _ in flipped = false }
        .onChange(of: node.phase) { _, phase in if phase != .online { showAMS = false } }
    }
}

private struct IssueList: View {
    let issues: [PrinterIssue]
    var body: some View {
        ForEach(issues) { issue in
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(issue.severity == .fatal ? Color.red : Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(issue.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Text(issue.id).textSelection(.enabled).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
        }
    }
}
