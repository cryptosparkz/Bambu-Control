import XCTest
@testable import BambuControl

final class KeychainInteractionTests: XCTestCase {
    private enum Failure: Error { case inspect, disable, read, restore }

    func testReadRunsSilentlyAndRestoresInteraction() throws {
        var allowed = true
        let value = try KeychainInteraction.silently(isAllowed: { allowed }, setAllowed: { allowed = $0 }) {
            XCTAssertFalse(allowed)
            return 42
        }
        XCTAssertTrue(allowed)
        XCTAssertEqual(value, 42)
    }

    func testAlreadyDisabledStaysDisabled() throws {
        let value = try KeychainInteraction.silently(isAllowed: { false }, setAllowed: { _ in
            XCTFail("Do not change the caller's disabled state")
        }) { 42 }
        XCTAssertEqual(value, 42)
    }

    func testReadFailureRestoresInteractionBeforeThrowing() {
        var allowed = true
        XCTAssertThrowsError(try KeychainInteraction.silently(isAllowed: { allowed }, setAllowed: { allowed = $0 }) {
            XCTAssertFalse(allowed)
            throw Failure.read
        }) { error in
            XCTAssertTrue(allowed)
            XCTAssertEqual(error as? Failure, .read)
        }
    }

    func testFailedInspectionNeverChangesStateOrReads() {
        XCTAssertThrowsError(try KeychainInteraction.silently(isAllowed: { throw Failure.inspect }, setAllowed: { _ in
            XCTFail("Unknown interaction state")
        }) { XCTFail("Unsafe read") }) { XCTAssertEqual($0 as? Failure, .inspect) }
    }

    func testFailedDisableRestoresStateWithoutReading() {
        var allowed = true
        XCTAssertThrowsError(try KeychainInteraction.silently(isAllowed: { allowed }, setAllowed: {
            allowed = $0
            if !allowed { throw Failure.disable }
        }) { XCTFail("Unsafe read") }) { XCTAssertEqual($0 as? Failure, .disable) }
        XCTAssertTrue(allowed)
    }

    func testFailedRestoreIsReported() {
        XCTAssertThrowsError(try KeychainInteraction.silently(isAllowed: { true }, setAllowed: {
            if $0 { throw Failure.restore }
        }) { 42 }) { XCTAssertEqual($0 as? Failure, .restore) }
    }
}
