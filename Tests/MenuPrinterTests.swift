import Foundation
import XCTest
@testable import BambuControl

final class MenuPrinterTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_745_000_000)

    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "MenuPrinterTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func job(_ progress: Int, minutes: Int = 15) -> PrinterStatus {
        var status = PrinterStatus()
        status.state = .printing
        status.updatedAt = now
        status.hasProgress = true
        status.progress = progress
        status.hasRemainingTime = true
        status.remainingMinutes = minutes
        return status
    }

    func testDefaultsShowAllPrintersAndOnlyHiddenSlotsAreSaved() throws {
        let defaults = try isolatedDefaults()
        var selection = MenuPrinterSelection(defaults: defaults)
        XCTAssertTrue(Slot.allCases.allSatisfy { selection[$0] })

        selection[.h2d] = false
        selection[.a1Mini] = false
        selection.save(to: defaults)
        let hidden = try XCTUnwrap(defaults.stringArray(forKey: "hiddenMenuPrinters"))
        XCTAssertEqual(hidden.sorted(), ["A1 mini", "H2D"])

        var restored = MenuPrinterSelection(defaults: defaults)
        XCTAssertTrue(restored[.p2s])
        XCTAssertFalse(restored[.h2d])
        XCTAssertFalse(restored[.a1Mini])
        restored[.a1Mini] = true
        restored.save(to: defaults)
        XCTAssertEqual(defaults.stringArray(forKey: "hiddenMenuPrinters"), ["H2D"])
        XCTAssertTrue(MenuPrinterSelection(defaults: defaults)[.a1Mini])
    }

    func testHiddenPauseAndErrorCannotOverrideVisibleProgressOrIcon() throws {
        var selection = MenuPrinterSelection(defaults: try isolatedDefaults())
        var paused = job(91)
        paused.state = .paused
        paused.issues = [.init(id: "TEST", severity: .serious, message: "Test warning", wikiURL: nil)]
        let paired: [(Slot, PrinterStatus?)] = [(.p2s, job(38)), (.h2d, paused), (.a1Mini, nil)]

        let before = MenuSummary(paired: paired, selection: selection, info: .percentOnly, names: true)
        XCTAssertEqual(before.state, .paused)
        XCTAssertTrue(before.alert)
        XCTAssertEqual(before.fraction, 0.91)
        selection[.h2d] = false
        for mode in [MenuInfo.percentOnly, .icon] {
            let after = MenuSummary(paired: paired, selection: selection, info: mode, names: true)
            XCTAssertEqual(after.title, mode == .icon ? "" : "P2S 38%")
            XCTAssertEqual(after.state, .printing)
            XCTAssertEqual(after.fraction, 0.38)
            XCTAssertFalse(after.alert)
            XCTAssertFalse(after.offline)
        }
    }

    func testHiddenOnlinePrinterCannotMaskVisibleDisconnection() throws {
        var selection = MenuPrinterSelection(defaults: try isolatedDefaults())
        selection[.p2s] = false
        let paired: [(Slot, PrinterStatus?)] = [(.p2s, job(82)), (.h2d, nil)]
        let summary = MenuSummary(paired: paired, selection: selection, info: .both, names: true)
        XCTAssertTrue(summary.offline)
        XCTAssertNil(summary.state)
        XCTAssertEqual(summary.fraction, 0)
        XCTAssertEqual(summary.title, "")
        XCTAssertFalse(summary.alert)

        // A visible slot that has never been paired should not count as disconnected.
        selection[.h2d] = false
        XCTAssertTrue(selection[.a1Mini])
        XCTAssertFalse(MenuSummary(paired: paired, selection: selection, info: .both, names: true).offline)
    }

    func testHidingEveryPrinterPersistsAndLeavesANeutralMenuIcon() throws {
        let defaults = try isolatedDefaults()
        var selection = MenuPrinterSelection(defaults: defaults)
        for slot in Slot.allCases { selection[slot] = false }
        selection.save(to: defaults)
        let restored = MenuPrinterSelection(defaults: defaults)
        XCTAssertTrue(Slot.allCases.allSatisfy { !restored[$0] })
        var failed = job(90)
        failed.state = .failed
        let paired: [(Slot, PrinterStatus?)] = [(.p2s, job(21)), (.h2d, failed), (.a1Mini, nil)]
        for mode in MenuInfo.allCases {
            let summary = MenuSummary(paired: paired, selection: restored, info: mode, names: true)
            XCTAssertEqual(summary.title, "")
            XCTAssertNil(summary.state)
            XCTAssertEqual(summary.fraction, 0)
            XCTAssertFalse(summary.alert)
            XCTAssertFalse(summary.offline)
        }
    }

    func testSelectionPreservesOrderNamesAndEveryDisplayMode() throws {
        var selection = MenuPrinterSelection(defaults: try isolatedDefaults())
        selection[.h2d] = false
        let first = job(44, minutes: 9)
        let last = job(73, minutes: 35)
        let paired: [(Slot, PrinterStatus?)] = [(.a1Mini, first), (.h2d, job(99)), (.p2s, last)]
        let a = Format.finish(try XCTUnwrap(first.estimatedEnd), now: now, compact: true)
        let b = Format.finish(try XCTUnwrap(last.estimatedEnd), now: now, compact: true)
        let modes: [(MenuInfo, String, String)] = [
            (.percent, "44% → \(a)", "73% → \(b)"),
            (.percentOnly, "44%", "73%"),
            (.time, "9m", "35m"),
            (.both, "44% → \(a) 9m", "73% → \(b) 35m"),
            (.icon, "", "")
        ]
        for (mode, left, right) in modes {
            for names in [true, false] {
                let menu = MenuSummary(paired: paired, selection: selection, info: mode, names: names, now: now)
                let title = names ? "A1 mini \(left)  ·  P2S \(right)" : "\(left)  ·  \(right)"
                XCTAssertEqual(menu.title, mode == .icon ? "" : title)
                XCTAssertEqual(menu.fraction, 0.44)
            }
        }
    }
}
