import Foundation
import XCTest
@testable import BambuControl

final class DashboardLayoutTests: XCTestCase {
    func testInitialSizeFitsCardsOnReopen() {
        let compact = DashboardLayout.openingSize(contentHeight: 218, visibleHeight: 900)
        let regular = DashboardLayout.openingSize(contentHeight: 503.25, visibleHeight: 900)
        XCTAssertEqual(compact, CGSize(width: 410, height: 320))
        XCTAssertEqual(regular, CGSize(width: 410, height: 504))
    }

    func testTallDashboardLeavesSpaceBelowMenuBar() {
        XCTAssertEqual(DashboardLayout.openingSize(contentHeight: 1400, visibleHeight: 1200).height, 780)
        XCTAssertEqual(DashboardLayout.openingSize(contentHeight: 1400, visibleHeight: 720).height, 666)
        for height: CGFloat in [365, 480.75, 640, 768, 1024, 1800] {
            for content: CGFloat in [0, 280, 420, 640, 2200] {
                let size = DashboardLayout.openingSize(contentHeight: content, visibleHeight: height)
                XCTAssertEqual(size.width, 410)
                XCTAssertGreaterThan(size.height, 0)
                XCTAssertLessThanOrEqual(size.height + 54, height)
            }
        }
    }

    func testMissingMeasurementsFallBackToUsableSize() {
        for invalid: CGFloat in [0, -1, .nan, .infinity] {
            let size = DashboardLayout.openingSize(contentHeight: invalid, visibleHeight: invalid)
            XCTAssertEqual(size, CGSize(width: 410, height: 420))
        }
    }

    func testSettingsUseTheChosenDisplaysCoordinateSpace() {
        let window = CGSize(width: 526, height: 542)
        for screen in [
            CGRect(x: 64, y: 0, width: 1360, height: 840),
            CGRect(x: -1920, y: 60, width: 1920, height: 1024),
            CGRect(x: 1440, y: -600, width: 1536, height: 880),
            CGRect(x: 0, y: 900, width: 1600, height: 1100)
        ] {
            let origin = DashboardLayout.settingsOrigin(size: window, in: screen)
            let frame = CGRect(origin: origin, size: window)
            XCTAssertTrue(screen.contains(frame))
            XCTAssertEqual(frame.midX, screen.midX, accuracy: 0.5)
            XCTAssertEqual(frame.midY, screen.midY, accuracy: 0.5)
        }
    }
}
