import Foundation
import XCTest
@testable import BambuControl

final class AppReleaseTests: XCTestCase {
    // Synthetic bytes exercise the caller-supplied verifier boundary, never a real signing key.
    private let signature = Data(repeating: 0xff, count: 64)
    private let digest = String(repeating: "01abcdef", count: 8)

    private func payload(_ changes: [String: Any] = [:]) throws -> Data {
        var fields: [String: Any] = [
            "identifier": "local.BambuControl", "version": "1.2", "build": 3, "size": 1024, "sha256": digest
        ]
        for (key, value) in changes { fields[key] = value }
        return try JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys])
    }

    private func wrap(_ data: Data, signature bytes: Data? = nil) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "payload": data.base64EncodedString(), "signature": (bytes ?? signature).base64EncodedString()
        ])
    }

    private func accept(_ data: Data) throws -> AppRelease {
        try AppRelease.verified(data) { _, _ in true }
    }

    func testPreservesSignedBytesAndUsesOnlyBuildForUpdates() throws {
        let original = try payload()
        var calls = 0
        let release = try AppRelease.verified(wrap(original)) { signed, proof in
            calls += 1
            XCTAssertEqual(signed, original)
            XCTAssertEqual(proof, signature)
            return true
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(release.identifier, "local.BambuControl")
        XCTAssertEqual(release.version, "1.2")
        XCTAssertEqual(release.size, 1024)
        XCTAssertEqual(release.sha256, digest)
        XCTAssertEqual(release.filename, "Bambu-Control-1.2.zip")
        XCTAssertEqual(release.folderName, "Bambu-Control-1.2")
        XCTAssertTrue(release.isNewer(than: 2))
        XCTAssertFalse(release.isNewer(than: 3))
        XCTAssertFalse(release.isNewer(than: 4))
    }

    func testSignatureCheckedBeforeParsingEvenMalformedMetadata() throws {
        for data in [try payload(), Data("invalid JSON".utf8)] {
            var calls = 0
            let envelope = try wrap(data)
            XCTAssertThrowsError(try AppRelease.verified(envelope) { _, _ in
                calls += 1
                return false
            }) { error in
                XCTAssertEqual(error as? AppRelease.ValidationError, .untrusted)
            }
            XCTAssertEqual(calls, 1)
        }
    }

    func testOuterEnvelopeStrictnessAndByteLimit() throws {
        let valid = try wrap(payload())
        let maximum = valid + Data(repeating: 32, count: 16 * 1024 - valid.count)
        XCTAssertNoThrow(try accept(maximum))
        let proof = signature.base64EncodedString()
        let validText = String(decoding: valid, as: UTF8.self)
        let invalid = [
            Data(), Data("{}".utf8), maximum + Data([32]), try wrap(Data()),
            try wrap(payload(), signature: Data(repeating: 0, count: 63)),
            try wrap(payload(), signature: Data(repeating: 0, count: 65)),
            Data("{\"payload\":\"!!\",\"signature\":\"\(proof)\"}".utf8),
            Data("{\"payload\":\"YQ==\",\"signature\":\"?\"}".utf8),
            Data(("{\"extra\":\"value\"," + validText.dropFirst()).utf8),
            Data(("{\"signature\":\"\(proof)\"," + validText.dropFirst()).utf8)
        ]
        for envelope in invalid {
            XCTAssertThrowsError(try AppRelease.verified(envelope) { _, _ in
                XCTFail("The verifier received an invalid envelope")
                return true
            }) { error in
                XCTAssertEqual(error as? AppRelease.ValidationError, .invalidEnvelope)
            }
        }
    }

    func testVersionAndPackageBoundaries() throws {
        for size in [29, 16 * 1024 * 1024] {
            let release = try accept(wrap(payload(["size": size, "version": "10.20.30"])))
            XCTAssertEqual(release.size, size)
            XCTAssertEqual(release.version, "10.20.30")
        }
        for version in ["", "1", ".2", "2.", "1..2", "1.2.3.4", "../2", "1.2/path", "1.2\n",
                        "1.2-beta", "１.２", "1.٢", "+1.3", " 1.2"] {
            XCTAssertThrowsError(try accept(wrap(payload(["version": version]))), version)
        }
    }

    func testRejectsWrongAppAndInvalidPackageDescriptions() throws {
        for changes: [String: Any] in [
            ["identifier": "local.OtherApp"], ["identifier": "local.bambucontrol"],
            ["build": 0], ["build": -1], ["build": true], ["build": "3"],
            ["size": 28], ["size": 16 * 1024 * 1024 + 1], ["size": 123.45], ["size": NSNull()],
            ["sha256": digest.uppercased()], ["sha256": digest + "a"],
            ["sha256": String(digest.dropFirst())], ["sha256": String(repeating: "g", count: 64)],
            ["filename": "../untrusted.bin"], ["url": "unused"]
        ] {
            let envelope = try wrap(payload(changes))
            XCTAssertThrowsError(try accept(envelope), "\(changes)") { error in
                XCTAssertNotNil((error as? LocalizedError)?.errorDescription)
            }
        }
    }

    func testMissingDuplicateOrAmbiguousIntegerFields() throws {
        let rest = #""identifier":"local.BambuControl","version":"1.2","size":64,"sha256":"\#(digest)""#
        for text in ["{\(rest)}", "{\(rest),\"build\":3,\"build\":4}", "{\(rest),\"build\":3.0}",
                     "{\(rest),\"build\":3e0}", "{\(rest),\"build\":9999999999999999999999999}",
                     "{\(rest),\"build\":3,}"] {
            let envelope = try wrap(Data(text.utf8))
            XCTAssertThrowsError(try accept(envelope))
        }
    }
}

extension AppReleaseTests {
    func testReleaseURLPolicy() {
        for address in [
            "https://github.com/cryptosparkz/Bambu-Control/releases/latest/download/release.json",
            "https://github.com/cryptosparkz/Bambu-Control/releases/download/v1.8/Bambu-Control-1.8.zip",
            "https://release-assets.githubusercontent.com/github-production-release-asset/a",
            "https://objects.githubusercontent.com/a"
        ] {
            XCTAssertTrue(GitHubReleaseURL.isAllowed(URL(string: address)))
        }
        for address in [
            "http://github.com/cryptosparkz/Bambu-Control/releases/latest",
            "https://github.com/another/project/releases/download/v1.0/file.zip",
            "https://release-assets.githubusercontent.com.example.com/file.zip",
            "https://objects.githubusercontent.com:8080/file.zip",
            "https://example.com@objects.githubusercontent.com/file.zip",
            "file:///tmp/file.zip"
        ] {
            XCTAssertFalse(GitHubReleaseURL.isAllowed(URL(string: address)))
        }
        XCTAssertFalse(GitHubReleaseURL.isAllowed(nil))
    }
}
