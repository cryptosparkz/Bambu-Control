import AppKit
import SwiftUI

/// Offline preflight invoked by the Mac installer before replacing an application.
/// Nothing is displayed. An unstarted fleet has no credentials, connections or subscriptions.
@MainActor
enum NativeCheck {
    static func run() {
        guard CommandLine.arguments.count == 3 else { fail("Missing test fixture directory.") }
        let folder = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        guard !BambuTrust.anchors.isEmpty else { fail("Missing printer certificates.") }
        for name in ["hms_en.json", "filaments.json", "AppIcon.icns", "LICENSE"] {
            guard Bundle.main.url(forResource: name, withExtension: nil) != nil else { fail("Missing \(name)") }
        }
        // Exercise the visibility controls without changing this Mac's saved choices.
        let suite = "local.BambuControl.preflight.\(UUID().uuidString)"
        guard let preferences = UserDefaults(suiteName: suite) else { fail("Cannot isolate test preferences.") }
        defer { preferences.removePersistentDomain(forName: suite) }
        let fleet = Fleet(visibilityDefaults: preferences)
        let opening = Dashboard.openingSize(fleet: fleet, visibleHeight: 720)
        let dashboard = Dashboard(fleet: fleet, height: opening.height)
        check("dashboard", dashboard, expected: opening)
        fleet.dropdownPrinters[.p2s] = false
        fleet.dropdownPrinters[.h2d] = false
        guard fleet.dashboardPrinters.map(\.slot) == [.a1Mini],
              fleet.menuPrinters.visibleSlots == Slot.allCases else { fail("Dropdown selection mismatch.") }
        check("single printer", dashboard, expected: opening)
        fleet.dropdownPrinters[.a1Mini] = false
        guard fleet.dashboardPrinters.isEmpty else { fail("Couldn’t hide all printers.") }
        check("empty dropdown", dashboard, expected: opening)
        fleet.dropdownPrinters.showAll()
        guard fleet.dashboardPrinters.map(\.slot) == Slot.allCases else { fail("Couldn’t restore printers.") }
        // Simulate new rows arriving while open, without a printer connection.
        fleet.printers.first?.notice = String(repeating: "Offline layout check. ", count: 200)
        check("dashboard overflow", dashboard, expected: opening)
        let small = CGSize(width: DashboardLayout.width, height: 320)
        check("short dashboard", Dashboard(fleet: fleet, height: small.height), expected: small)
        fleet.printers.first?.notice = nil
        for page in SettingsPage.allCases {
            fleet.settingsPage = page
            if page == .printers {
                for slot in Slot.allCases {
                    fleet.selection = slot
                    check(slot.rawValue + " settings", SettingsView(fleet: fleet))
                }
            } else {
                check(page.rawValue, SettingsView(fleet: fleet))
            }
        }
        for node in fleet.printers {
            let slot = node.slot
            let url = folder.appendingPathComponent(slot.rawValue + ".json")
            var doc = ReportDocument()
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  doc.apply(json) else { fail("Missing test report for \(slot.rawValue)") }
            guard let model = PrinterModel.find(code: slot.code) else { fail("Missing model for \(slot.rawValue)") }
            let serial = model.serialPrefix + "TESTDEVICE"
            let report = ReportParser.status(from: doc, hms: .shared, serial: serial)
            guard report.hasLayer, report.hasProgress, report.hasRemainingTime,
                  (report.secondNozzle != nil) == (model.nozzleCount == 2) else { fail("Incomplete report for \(slot.rawValue)") }
            if slot == .a1Mini {
                guard report.hasBed, report.hasNozzle, report.chamber == nil,
                      report.chamberLightOn != nil, report.chamberLight2On == nil,
                      report.ams.first?.kind == .lite else { fail("Incomplete A1 mini readings.") }
            }
            let image = MenuBarIcon.image(state: report.state, progress: Double(report.progress) / 100,
                                          alert: false, offline: false)
            guard image.isValid, image.isTemplate else { fail("Invalid menu image.") }
            // Exercise the interactive layout offline even when a fixture reports locked controls.
            var sampleJob = report
            sampleJob.controlPolicyReported = true
            sampleJob.controlsLocked = false
            sampleJob.state = .printing
            sampleJob.is3DPrint = true
            for theme in [ColorScheme.light, .dark] {
                let sample = VStack {
                    Text("Offline interface test · \(slot.rawValue)")
                    HStack {
                        StateBadge(status: report)
                        Spacer()
                        if let lights = ChamberLights(report) {
                            ChamberLightButton(node: node, lights: lights, target: node.monitor.target)
                        }
                    }
                    PrintProgress(report: report, compact: false)
                    Sensors(report: report, slot: slot)
                    ControlRow(node: node, report: sampleJob, target: node.monitor.target)
                    FilamentList(report: report, expanded: .constant(true))
                }
                .frame(width: 358)
                .disabled(true)
                .environment(\.colorScheme, theme)
                check(slot.rawValue, sample)
            }
        }
        print("Offline AppKit and SwiftUI checks passed.")
    }

    private static func check<V: View>(_ name: String, _ view: V, expected: CGSize? = nil) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 410, height: 720),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        let size = host.fittingSize
        if let expected, abs(size.width - expected.width) > 1 || abs(size.height - expected.height) > 1 {
            fail("The dashboard did not keep its opening size.")
        }
        guard size.width.isFinite, size.height.isFinite, (300...600).contains(size.width),
              (60...2400).contains(size.height) else { fail("Unexpected \(name) layout \(size)") }
        window.setContentSize(size)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            fail("Couldn’t render \(name).")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else { fail("Empty \(name) bitmap.") }
    }

    private static func fail(_ detail: String) -> Never {
        FileHandle.standardError.write(Data(("Bambu Control preflight failed. " + detail + "\n").utf8))
        exit(EXIT_FAILURE)
    }
}
