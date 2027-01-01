#if os(macOS)
import Security
import XCTest
@testable import BambuControl

/// These checks always fail the injected read before a network connection starts.
/// They never access the user's Keychain or saved printer settings.
final class PrinterRestoreTests: XCTestCase {
    func testSystemPromptsDisabledOnlyWithinTheRead() async throws {
        try await MainActor.run {
            func interactionAllowed() throws -> Bool {
                var allowed: DarwinBoolean = false
                let status = SecKeychainGetUserInteractionAllowed(&allowed)
                guard status == errSecSuccess else { throw Credentials.Failure(status: status) }
                return allowed.boolValue
            }
            let previous = try interactionAllowed()
            let during = try Credentials.withoutPrompts { try interactionAllowed() }
            XCTAssertFalse(during)
            XCTAssertEqual(try interactionAllowed(), previous)
        }
    }

    func testLockedCodePreservesPairingAndOnlyRetriesSilently() async throws {
        try await MainActor.run {
            let suite = "local.BambuControl.restore.\(UUID().uuidString)"
            let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { preferences.removePersistentDomain(forName: suite) }
            for slot in Slot.allCases {
                let model = try XCTUnwrap(PrinterModel.find(code: slot.code))
                let serial = model.serialPrefix + "TESTDEVICE"
                let config = PrinterConfig(host: "192.168.1.100", serial: serial, name: slot.rawValue, modelCode: slot.code)
                let key = "printer." + slot.rawValue
                let data = try JSONEncoder().encode(config)
                preferences.set(data, forKey: key)
                var reads = 0
                let node = PrinterNode(slot, defaults: preferences) { account in
                    XCTAssertEqual(account, serial)
                    reads += 1
                    throw Credentials.Failure(status: reads == 1 ? errSecInteractionNotAllowed : errSecAuthFailed)
                }
                node.restore()
                XCTAssertEqual(node.savedCodeIssue, .unavailable)
                XCTAssertEqual(node.phase, .idle)
                XCTAssertTrue(node.linkDetail.contains("Connect"))
                let report = DiscoveredPrinter(serial: serial, host: config.host, name: slot.rawValue,
                                               modelCode: slot.code, lastSeen: Date())
                for _ in 0..<5 { node.announced(report) }
                XCTAssertEqual(reads, 1)
                node.refresh()
                XCTAssertEqual(reads, 2)
                XCTAssertEqual(node.savedCodeIssue, .unavailable)
                XCTAssertEqual(node.config, config)
                XCTAssertEqual(preferences.data(forKey: key), data)
            }
        }
    }

    func testOnlyPairedPrintersReadAndMissingCodeHasRecovery() async throws {
        try await MainActor.run {
            let suite = "local.BambuControl.missing.\(UUID().uuidString)"
            let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { preferences.removePersistentDomain(forName: suite) }
            var reads = 0
            let node = PrinterNode(.p2s, defaults: preferences) { _ in
                reads += 1
                throw Credentials.Failure(status: errSecItemNotFound)
            }
            node.restore()
            node.refresh()
            XCTAssertEqual(reads, 0)
            let config = PrinterConfig(host: "192.168.1.101", serial: "22ETESTDEVICE", name: "P2S", modelCode: "N7")
            preferences.set(try JSONEncoder().encode(config), forKey: "printer.P2S")
            node.restore()
            XCTAssertEqual(reads, 1)
            XCTAssertEqual(node.savedCodeIssue, .missing)
            XCTAssertEqual(node.config, config)
            XCTAssertEqual(node.phase, .idle)
        }
    }
}
#endif
