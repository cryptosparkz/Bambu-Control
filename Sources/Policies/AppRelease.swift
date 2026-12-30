import Foundation

/// Description of the signed source release for this app. Only verified(_:verify:)
/// authenticates metadata. Decoding a payload alone does not establish its origin.
struct AppRelease: Decodable, Equatable, Sendable {
    let identifier: String
    let version: String
    let build: Int
    let size: Int
    let sha256: String

    var folderName: String { "Bambu-Control-\(version)" }
    var filename: String { folderName + ".zip" }

    func isNewer(than build: Int) -> Bool { self.build > build }

    enum ValidationError: LocalizedError, Equatable {
        case invalidEnvelope, untrusted, wrongApp, invalidRelease

        var errorDescription: String? {
            switch self {
            case .invalidEnvelope: return "The update information is incomplete or unreadable."
            case .untrusted: return "Bambu Control couldn’t verify the update signature."
            case .wrongApp: return "This update belongs to a different application."
            case .invalidRelease: return "The update has an invalid version, build number or package description."
            }
        }
    }

    private struct Envelope: Decodable {
        let payload: String
        let signature: String
    }

    static func verified(_ envelope: Data, verify: (Data, Data) -> Bool) throws -> AppRelease {
        guard envelope.count <= 16 * 1024,
              isFlatObject(envelope, fields: 2),
              let wrapper = try? JSONDecoder().decode(Envelope.self, from: envelope),
              let payload = decodeBase64(wrapper.payload), !payload.isEmpty,
              let signature = decodeBase64(wrapper.signature), signature.count == 64 else {
            throw ValidationError.invalidEnvelope
        }
        // Verify the exact signed bytes before interpreting any metadata.
        guard verify(payload, signature) else { throw ValidationError.untrusted }
        guard isFlatObject(payload, fields: 5) else { throw ValidationError.invalidRelease }
        do {
            return try JSONDecoder().decode(AppRelease.self, from: payload)
        } catch let error as ValidationError {
            throw error
        } catch {
            throw ValidationError.invalidRelease
        }
    }

    private enum CodingKeys: String, CodingKey { case identifier, version, build, size, sha256 }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try fields.decode(String.self, forKey: .identifier)
        version = try fields.decode(String.self, forKey: .version)
        build = try fields.decode(Int.self, forKey: .build)
        size = try fields.decode(Int.self, forKey: .size)
        sha256 = try fields.decode(String.self, forKey: .sha256)

        guard identifier == "local.BambuControl" else { throw ValidationError.wrongApp }
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              build > 0, (29...16 * 1024 * 1024).contains(size),
              sha256.utf8.count == 64,
              sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw ValidationError.invalidRelease
        }
    }

    private static func decodeBase64(_ text: String) -> Data? {
        guard let bytes = Data(base64Encoded: text), bytes.base64EncodedString() == text else { return nil }
        return bytes
    }

    /// JSONDecoder accepts duplicate keys and integral floats. Both objects have only
    /// required fields, so counting separators outside strings catches extra or duplicate
    /// fields. Only unsigned decimal integer literals are permitted outside strings.
    /// JSONDecoder checks the JSON grammar, strings, required keys and value types.
    private static func isFlatObject(_ bytes: Data, fields: Int) -> Bool {
        var quoted = false
        var escaped = false
        var colons = 0
        var commas = 0
        for byte in bytes {
            if quoted {
                if escaped { escaped = false }
                else if byte == UInt8(ascii: "\\") { escaped = true }
                else if byte == UInt8(ascii: "\"") { quoted = false }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): quoted = true
            case UInt8(ascii: ":"): colons += 1
            case UInt8(ascii: ","): commas += 1
            case 9, 10, 13, 32, 48...57, UInt8(ascii: "{"), UInt8(ascii: "}"): break
            default: return false
            }
        }
        return !quoted && colons == fields && commas == fields - 1
    }
}

/// GitHub redirects latest assets through the tagged release and its asset CDN.
/// The signature and digest checks still apply to everything downloaded.
enum GitHubReleaseURL {
    static func isAllowed(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        switch host {
        case "github.com":
            return url.path.hasPrefix("/cryptosparkz/Bambu-Control/releases/")
        case "release-assets.githubusercontent.com", "objects.githubusercontent.com":
            return true
        default:
            return false
        }
    }
}
