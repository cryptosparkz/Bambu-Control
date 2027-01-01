import AppKit
import SwiftUI

@main @MainActor
struct BambuControl {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--check-interface") {
            NativeCheck.run()
            return
        }
        if let identifier = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            other.activate(options: [])
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let fleet = Fleet()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var settings: NSWindow?
    private var last: MenuSummary?

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureEditing()
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        item.button?.imagePosition = .imageLeading
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        fleet.menuChanged = { [weak self] in self?.refreshMenu() }
        fleet.showSettings = { [weak self] in self?.openSettings() }
        fleet.alerts.onOpen = { [weak self] in self?.present() }
        refreshMenu()
        if item.isVisible && item.button?.image != nil {
            UserDefaults.standard.set(SoftwareUpdates.build, forKey: "LastMenuBuild")
            UserDefaults.standard.set(Int(Date().timeIntervalSince1970), forKey: "LastMenuReady")
        }
        fleet.start()
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(retrySavedCodes(_:)), name: event, object: nil)
        }
        if fleet.printers.allSatisfy({ $0.config == nil }) { openSettings() }
    }

    @objc private func retrySavedCodes(_ notification: Notification) {
        // Normal sessions already reconnect on wake using their in-memory code.
        for node in fleet.printers where node.savedCodeIssue == .unavailable {
            node.refresh()
        }
    }

    private func refreshMenu() {
        let summary = fleet.menu
        guard summary != last, let button = item.button else { return }
        last = summary
        button.image = MenuBarIcon.image(state: summary.state, progress: summary.fraction,
                                         alert: summary.alert, offline: summary.offline)
        button.title = summary.title.isEmpty ? "" : " " + summary.title
        let label = "Bambu Control " + summary.title
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    @objc private func toggle() {
        if popover.isShown { popover.performClose(nil) } else { present() }
    }

    private func present() {
        guard let button = item.button, !popover.isShown else { return }
        let screen = button.window?.screen ?? NSScreen.main
        let size = Dashboard.openingSize(fleet: fleet, visibleHeight: screen?.visibleFrame.height ?? 780)
        let host = NSHostingController(rootView: Dashboard(fleet: fleet, height: size.height))
        // Only AppKit sets the outer size, and only while the popover is closed.
        // Expanding cards, notices and live reports change the scroll area inside it.
        host.sizingOptions = []
        host.view.setFrameSize(size)
        popover.contentViewController = host
        popover.contentSize = size

        // Keep the anchor stationary even when the menu text gains or loses digits.
        if button.bounds.width > 0 { item.length = button.bounds.width }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown {
            host.view.window?.makeKey()
        } else {
            item.length = NSStatusItem.variableLength
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        item.length = NSStatusItem.variableLength
    }

    private func openSettings() {
        let screen = popover.contentViewController?.view.window?.screen ?? item.button?.window?.screen ?? NSScreen.main
        popover.performClose(nil)
        let firstOpen = settings == nil
        if firstOpen {
            let controller = NSHostingController(rootView: SettingsView(fleet: fleet))
            let window = NSWindow(contentViewController: controller)
            window.title = "Bambu Control"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.collectionBehavior.insert(.moveToActiveSpace)
            settings = window
        }
        if let window = settings, let screen, firstOpen || (!window.isVisible && window.screen != screen) {
            window.setFrameOrigin(DashboardLayout.settingsOrigin(size: window.frame.size, in: screen.visibleFrame))
        }
        if fleet.settingsPage == .printers { fleet.search() }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { present() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch fleet.updates.state {
        case .building, .downloading:
            let alert = NSAlert()
            alert.messageText = "Bambu Control is preparing an update"
            alert.informativeText = "The app will restart automatically when it’s ready."
            alert.runModal()
            return .terminateCancel
        default: return .terminateNow
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Accessory apps need an Edit menu for standard shortcuts in the pairing fields.
    private func configureEditing() {
        let menu = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Quit Bambu Control", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        menu.addItem(appItem)
        appItem.submenu = app
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        menu.addItem(editItem)
        editItem.submenu = edit
        NSApp.mainMenu = menu
    }
}
