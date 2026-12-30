import Foundation
import XCTest
@testable import BambuControl

final class DropdownPrinterTests: XCTestCase {
    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "DropdownPrinterTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testFreshInstallShowsEveryCardInPrinterOrder() throws {
        let defaults = try isolatedDefaults()
        let cards = MenuPrinterSelection(defaults: defaults, location: .dropdown)
        XCTAssertEqual(cards.visibleSlots, [.p2s, .h2d, .a1Mini])
        XCTAssertTrue(Slot.allCases.allSatisfy { cards[$0] })
        XCTAssertEqual(MenuPrinterSelection(defaults: defaults).visibleSlots, Slot.allCases)
    }

    func testUpgradeFrom17KeepsStatusBarOptOutsAndShowsAllCards() throws {
        let defaults = try isolatedDefaults()
        defaults.set(["A1 mini", "H2D"], forKey: "hiddenMenuPrinters")
        var cards = MenuPrinterSelection(defaults: defaults, location: .dropdown)
        XCTAssertEqual(cards.visibleSlots, Slot.allCases)
        XCTAssertEqual(MenuPrinterSelection(defaults: defaults).visibleSlots, [.p2s])

        cards[.p2s] = false
        cards.save(to: defaults)
        XCTAssertEqual(defaults.stringArray(forKey: "hiddenDropdownPrinters"), ["P2S"])
        XCTAssertEqual(defaults.stringArray(forKey: "hiddenMenuPrinters"), ["A1 mini", "H2D"])
        XCTAssertEqual(MenuPrinterSelection(defaults: defaults, location: .dropdown).visibleSlots, [.h2d, .a1Mini])

        var bar = MenuPrinterSelection(defaults: defaults)
        bar[.h2d] = true
        bar.save(to: defaults)
        XCTAssertEqual(MenuPrinterSelection(defaults: defaults).visibleSlots, [.p2s, .h2d])
        XCTAssertEqual(MenuPrinterSelection(defaults: defaults, location: .dropdown).visibleSlots, [.h2d, .a1Mini])
    }

    func testEveryCardCombinationPreservesOrderAcrossReloads() throws {
        let defaults = try isolatedDefaults()
        var cards = MenuPrinterSelection(defaults: defaults, location: .dropdown)
        let slots = Slot.allCases
        for mask in 0..<(1 << slots.count) {
            // Toggle in reverse to distinguish printer order from insertion order.
            for (index, slot) in slots.enumerated().reversed() {
                cards[slot] = mask & (1 << index) != 0
            }
            let expected = slots.indices.filter { mask & (1 << $0) != 0 }.map { slots[$0] }
            XCTAssertEqual(cards.visibleSlots, expected)
            cards.save(to: defaults)
            cards = MenuPrinterSelection(defaults: defaults, location: .dropdown)
            XCTAssertEqual(cards.visibleSlots, expected)
        }
        XCTAssertNil(defaults.object(forKey: "hiddenMenuPrinters"))
    }

    func testShowAllRestoresCardsWithoutChangingStatusBarProgress() throws {
        let defaults = try isolatedDefaults()
        var bar = MenuPrinterSelection(defaults: defaults)
        bar[.a1Mini] = false
        bar.save(to: defaults)
        var printing = PrinterStatus()
        printing.state = .printing
        printing.hasProgress = true
        printing.progress = 37
        func statusBar() -> MenuSummary {
            MenuSummary(paired: [(.p2s, printing), (.a1Mini, printing)],
                        selection: MenuPrinterSelection(defaults: defaults), info: .percentOnly, names: true)
        }
        let original = statusBar()
        XCTAssertEqual(original.title, "P2S 37%")

        var cards = MenuPrinterSelection(defaults: defaults, location: .dropdown)
        for slot in Slot.allCases { cards[slot] = false }
        cards.save(to: defaults)
        var restored = MenuPrinterSelection(defaults: defaults, location: .dropdown)
        XCTAssertTrue(restored.visibleSlots.isEmpty)
        XCTAssertEqual(statusBar(), original)

        restored.showAll()
        XCTAssertEqual(restored.visibleSlots, Slot.allCases)
        restored.save(to: defaults)
        XCTAssertEqual(MenuPrinterSelection(defaults: defaults, location: .dropdown).visibleSlots, Slot.allCases)
        XCTAssertEqual(statusBar(), original)
    }
}
