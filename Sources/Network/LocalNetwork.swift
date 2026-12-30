import AppKit

/// macOS (15 and later) asks before an app talks to devices on the local network. Without that permission the
/// printers' announcements never arrive and connections fail, so the app says so and points to the switch.
enum LocalNetwork {
    static let advice = String(localized: "macOS is keeping Bambu Control off your local network. If prompted, click Allow. Otherwise turn on Bambu Control in System Settings → Privacy & Security → Local Network.")

    static func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork") else { return }
        NSWorkspace.shared.open(url)
    }
}
