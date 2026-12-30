import CryptoKit
import Foundation

struct UpdateProblem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Use anonymous HTTPS requests to the public GitHub release assets.
struct ReleaseClient {
    private static let releases = URL(string: "https://github.com/cryptosparkz/Bambu-Control/releases/")!
    private let publisher: Curve25519.Signing.PublicKey

    init() throws {
        guard let encoded = Bundle.main.object(forInfoDictionaryKey: "BambuUpdatePublicKey") as? String,
              let data = Data(base64Encoded: encoded), data.count == 32 else {
            throw UpdateProblem("This copy is missing its release verification key.")
        }
        publisher = try Curve25519.Signing.PublicKey(rawRepresentation: data)
    }

    func latest() async throws -> AppRelease {
        let data = try await fetch("latest/download/release.json", limit: 16 * 1024)
        return try AppRelease.verified(data) { payload, signature in
            publisher.isValidSignature(signature, for: payload)
        }
    }

    func source(for release: AppRelease) async throws -> Data {
        let path = "download/v\(release.version)/\(release.filename)"
        let data = try await fetch(path, limit: release.size)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == release.size, digest == release.sha256 else {
            throw UpdateProblem("The download couldn’t be verified. Your installed app is unchanged.")
        }
        return data
    }

    private func fetch(_ filename: String, limit: Int) async throws -> Data {
        let url = Self.releases.appendingPathComponent(filename)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 90
        let session = URLSession(configuration: configuration, delegate: ReleaseRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              GitHubReleaseURL.isAllowed(http.url),
              response.expectedContentLength <= Int64(limit) else {
            throw UpdateProblem("The update service is unavailable. Try again later.")
        }
        var bytes = Data()
        bytes.reserveCapacity(limit)
        for try await byte in stream {
            guard bytes.count < limit else { throw UpdateProblem("The update exceeds the expected size.") }
            bytes.append(byte)
        }
        return bytes
    }
}

private final class ReleaseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(GitHubReleaseURL.isAllowed(request.url) ? request : nil)
    }
}
