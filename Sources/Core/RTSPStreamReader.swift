import Foundation

struct RTSPMessage: Equatable {
    static func == (a: RTSPMessage, b: RTSPMessage) -> Bool {
        a.statusLine == b.statusLine && a.fields.elementsEqual(b.fields) { $0 == $1 }
    }

    let statusLine: String
    let status: Int
    let isResponse: Bool
    private let fields: [(name: String, value: String)]

    init(_ head: String) {
        let lines = head.components(separatedBy: "\r\n")
        statusLine = lines.first ?? ""
        isResponse = statusLine.hasPrefix("RTSP/")
        status = isResponse ? Int(statusLine.split(separator: " ").dropFirst().first ?? "") ?? 0 : 0
        fields = lines.dropFirst().compactMap { line in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return (String(line[..<colon]).trimmingCharacters(in: .whitespaces),
                    String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
        }
    }

    func header(_ name: String) -> String? {
        fields.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    func headers(_ name: String) -> [String] {
        fields.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map(\.value)
    }
}

/// Splits what arrives on the RTSP connection into responses (or requests) and interleaved RTP/RTCP packets
/// (`$`, channel, 16-bit length, packet). Everything here comes from the network, so every length is checked
/// before it's used: a bad one is reported as an error instead of being trusted.
struct RTSPStreamReader {
    enum Item: Equatable {
        case message(RTSPMessage, body: [UInt8])
        case packet(channel: UInt8, [UInt8])
    }

    enum Failure: Error, Equatable, CustomStringConvertible {
        case headerTooLong
        case badContentLength(String)
        case bodyTooLarge(Int)

        var description: String {
            switch self {
            case .headerTooLong: return "RTSP header too long"
            case .badContentLength(let value): return "RTSP Content-Length \"\(value.prefix(32))\""
            case .bodyTooLarge(let size): return size == .max ? "RTSP body too large" : "RTSP body of \(size) bytes"
            }
        }
    }

    /// The most a message's header may take before its blank line.
    static let maxHeader = 64 * 1024
    /// The largest body accepted. Cameras send bodies only with DESCRIBE (an SDP, a few hundred bytes).
    static let maxBody = 64 * 1024

    private var buffer: [UInt8] = []

    /// Adds received bytes and returns the items they completed. After a failure, the stream can't be trusted
    /// any more and the reader shouldn't be used again.
    mutating func append(_ data: some Sequence<UInt8>) throws -> [Item] {
        buffer.append(contentsOf: data)
        var items: [Item] = []
        var offset = 0
        defer { if offset > 0 { buffer.removeFirst(min(offset, buffer.count)) } }
        while offset < buffer.count {
            if buffer[offset] == 0x24 {  // '$': an interleaved RTP or RTCP packet
                guard buffer.count - offset >= 4 else { break }
                let channel = buffer[offset + 1]
                let length = Int(buffer[offset + 2]) << 8 | Int(buffer[offset + 3])
                guard buffer.count - offset >= 4 + length else { break }
                items.append(.packet(channel: channel, Array(buffer[(offset + 4)..<(offset + 4 + length)])))
                offset += 4 + length
            } else if buffer[offset] >= 0x41 && buffer[offset] <= 0x5A {  // 'A'…'Z': "RTSP/1.0 200 OK" or a request
                guard let headerEnd = buffer[offset...].firstRange(of: [13, 10, 13, 10])?.lowerBound else {
                    if buffer.count - offset > Self.maxHeader { throw Failure.headerTooLong }
                    break
                }
                guard headerEnd - offset <= Self.maxHeader else { throw Failure.headerTooLong }
                let message = RTSPMessage(String(decoding: buffer[offset..<headerEnd], as: UTF8.self))
                let length = try Self.contentLength(of: message)
                let bodyStart = headerEnd + 4
                guard buffer.count - bodyStart >= length else { break }
                items.append(.message(message, body: Array(buffer[bodyStart..<(bodyStart + length)])))
                offset = bodyStart + length
            } else {
                offset += 1  // resynchronise on the next '$' or message
            }
        }
        return items
    }

    /// The body's size: digits only (no sign, no spaces inside), at most `maxBody`.
    static func contentLength(of message: RTSPMessage) throws -> Int {
        guard let value = message.header("Content-Length") else { return 0 }
        guard !value.isEmpty, value.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { throw Failure.badContentLength(value) }
        // More digits than any accepted size: reject before converting, which could overflow.
        guard value.utf8.count <= 6, let length = Int(value) else { throw Failure.bodyTooLarge(Int.max) }
        guard length <= maxBody else { throw Failure.bodyTooLarge(length) }
        return length
    }
}
