import CoreGraphics
import CoreMedia
import Foundation
import Network

struct CameraConfig {
    var host: String
    var serial: String
    var accessCode: String
    static let port: UInt16 = 322
}

enum CameraFailure: Error, Equatable {
    case unauthorized
    case unreachable(String)
    case timedOut
    case closed
    case unsupported(String)
    case malformed(String)

    var message: String {
        switch self {
        case .unauthorized: return String(localized: "The printer didn't accept the access code for the camera.")
        case .unreachable(let reason): return reason
        case .timedOut: return String(localized: "The camera stopped sending video.")
        case .closed: return String(localized: "The printer closed the camera connection.")
        case .unsupported(let reason): return reason
        case .malformed(let reason): return String(localized: "The camera sent something unexpected (\(reason)).", comment: "A technical detail, in English")
        }
    }
}

enum CameraEvent {
    /// The first frame is on its way: a short description of the stream ("H.264 · 1920×1080") and its picture size.
    case started(String, size: CGSize)
    /// A compressed video frame for `AVSampleBufferDisplayLayer`.
    case video(CMSampleBuffer, keyframe: Bool)
    case failed(CameraFailure)
}

/// The same chain and serial checks apply to video and to MQTT. The camera
/// never receives a live-view request or credentials until both checks pass.
final class CameraSocket {
    var onReady: (() -> Void)?
    var onData: ((Data) -> Void)?
    /// Called once, unless the owner closed the socket itself.
    var onClose: ((CameraFailure) -> Void)?
    private var verdict: BambuTrust.Verdict?

    private let host: String
    private let port: UInt16
    private let serial: String
    private let queue: DispatchQueue
    private var connection: NWConnection?
    private var closed = false

    init(host: String, port: UInt16, serial: String, queue: DispatchQueue) {
        self.host = host
        self.port = port
        self.serial = serial
        self.queue = queue
    }

    /// Call on `queue`.
    func open(timeout: TimeInterval = 10) {
        let tls = MQTTClient.tlsOptions(queue: queue) { [weak self] trust in
            guard let self else { return false }
            self.verdict = BambuTrust.evaluate(trust, serial: self.serial)
            return self.verdict == .trusted
        }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = Int(timeout)
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!,
                                using: NWParameters(tls: tls, tcp: tcp))
        connection = conn
        conn.stateUpdateHandler = { [weak self] state in self?.handle(state) }
        conn.start(queue: queue)
    }

    func send(_ data: Data) {
        guard let connection, !closed else { return }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error { self?.fail(.unreachable(MQTTClient.describe(error))) }
        })
    }

    /// Sends a last message, then closes without reporting it.
    func close(after last: Data? = nil) {
        guard let connection, !closed else { return }
        closed = true
        connection.stateUpdateHandler = nil
        if let last {
            connection.send(content: last, completion: .contentProcessed { _ in connection.cancel() })
        } else {
            connection.cancel()
        }
        self.connection = nil
    }

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            guard verdict == .trusted else {
                return fail(.unsupported("Couldn’t verify the camera’s identity."))
            }
            onReady?()
            receive()
        case .waiting(let error), .failed(let error):
            if case .rejected(let reason) = verdict {
                fail(.unsupported("Camera certificate rejected. " + reason))
            } else if connection?.currentPath?.unsatisfiedReason == .localNetworkDenied {
                fail(.unreachable(LocalNetwork.advice))
            } else {
                fail(.unreachable(MQTTClient.describe(error)))
            }
        case .cancelled:
            fail(.closed)
        default:
            break
        }
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 512 * 1024) { [weak self] data, _, complete, error in
            guard let self, !self.closed else { return }
            if let data, !data.isEmpty { self.onData?(data) }
            guard !self.closed else { return }
            if let error {
                self.fail(.unreachable(MQTTClient.describe(error)))
            } else if complete {
                self.fail(.closed)
            } else {
                self.receive()
            }
        }
    }

    private func fail(_ failure: CameraFailure) {
        guard !closed else { return }
        close()
        onClose?(failure)
    }
}
