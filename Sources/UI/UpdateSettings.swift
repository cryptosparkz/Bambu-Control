import AppKit
import SwiftUI

struct UpdateSettings: View {
    let fleet: Fleet
    private var updates: SoftwareUpdates { fleet.updates }
    private var pending: Bool { fleet.printers.contains { $0.pending != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 13) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().scaledToFit().frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Bambu Control").font(.title2.bold())
                    Text("Version \(SoftwareUpdates.version) · Build \(SoftwareUpdates.build)")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 12) {
                status
                HStack {
                    if case .available = updates.state {
                        Button("Install & Restart") {
                            updates.install { !fleet.printers.contains { $0.pending != nil } }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(pending)
                    } else {
                        Button("Check for Updates") { updates.check() }
                            .buttonStyle(.borderedProminent)
                            .disabled(updates.state.busy)
                    }
                    Spacer()
                    if updates.state.busy {
                        ProgressView().controlSize(.small)
                    } else if let date = updates.lastCheck {
                        Text("Last checked \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true).padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08)))

            Label {
                Text("GitHub is checked only when you ask. Your Mac verifies each release and builds it locally. Printer details and access codes stay on this Mac.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: { Image(systemName: "lock.shield") }
            .font(.callout).foregroundStyle(.secondary)

            HStack {
                Button("Show Bambu Control Folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                if FileManager.default.fileExists(atPath: UpdateInstaller.log.path) {
                    Button("View Update Log") { NSWorkspace.shared.open(UpdateInstaller.log) }
                }
            }
            Spacer(minLength: 0)
        }.padding(.top, 4)
    }

    @ViewBuilder private var status: some View {
        switch updates.state {
        case .idle: Text("Check for a newer version of the menu bar app.")
        case .checking: Text("Checking for updates…")
        case .current:
            Label("Bambu Control is up to date.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green).font(.headline)
        case .available(let release):
            Text("Bambu Control \(release.version) is available").font(.headline)
            Text(pending ? "Wait for the current printer command to finish." :
                    "Only Bambu Control restarts. Printing continues while the menu bar app reconnects.")
                .foregroundStyle(.secondary)
        case .downloading: Text("Downloading and verifying the update…")
        case .building: Text("Building and testing on your Mac. You can close this window.")
        case .restarting: Text("Restarting Bambu Control…")
        case .failed(let reason):
            Label("Update couldn’t finish", systemImage: "exclamationmark.triangle").font(.headline)
            Text(reason).lineLimit(4).help(reason)
        }
    }
}
