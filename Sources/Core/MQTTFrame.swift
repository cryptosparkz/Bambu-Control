import Foundation

/// Minimal MQTT 3.1.1 framing. Each connection owns its decoder, including partial bytes.
struct MQTTFrame: Equatable {
    let header: UInt8
    let body: Data

    var encoded: Data {
        var packet = Data([header])
        var length = body.count
        repeat {
            var byte = UInt8(length % 128)
            length /= 128
            if length > 0 { byte |= 0x80 }
            packet.append(byte)
        } while length > 0
        packet.append(body)
        return packet
    }

    /// Only this printer's current reports are eligible. A retained message describes
    /// a session from before the connection and must never enable a control.
    func report(for printer: PrinterConfig) -> (payload: Data, acknowledgement: Data?)? {
        guard header >> 4 == 3, header & 0x01 == 0, body.count >= 2 else { return nil }
        let qos = (header >> 1) & 0x03
        guard qos <= 1 else { return nil }
        let topicLength = Int(body[body.startIndex]) << 8 | Int(body[body.startIndex + 1])
        var offset = body.startIndex + 2 + topicLength
        guard offset <= body.endIndex,
              body[(body.startIndex + 2)..<offset].elementsEqual(printer.reportTopic.utf8) else { return nil }
        var acknowledgement: Data?
        if qos == 1 {
            guard offset + 2 <= body.endIndex else { return nil }
            acknowledgement = Data(body[offset..<(offset + 2)])
            offset += 2
        }
        return (Data(body[offset...]), acknowledgement)
    }

    struct Reader {
        enum Failure: Error { case invalidLength }
        private var buffer = Data()

        mutating func append(_ data: Data) throws -> [MQTTFrame] {
            buffer.append(data)
            var packets = [MQTTFrame]()
            var cursor = buffer.startIndex
            defer { buffer.removeSubrange(buffer.startIndex..<cursor) }
            while buffer.endIndex - cursor >= 2 {
                var multiplier = 1, length = 0, index = cursor + 1, done = false
                for _ in 0..<4 {
                    guard index < buffer.endIndex else { return packets }
                    let byte = Int(buffer[index])
                    length += (byte & 0x7F) * multiplier
                    multiplier *= 128
                    index += 1
                    if byte & 0x80 == 0 { done = true; break }
                }
                guard done, length <= 4 * 1024 * 1024 else { throw Failure.invalidLength }
                guard buffer.endIndex - index >= length else { return packets }
                let body = Data(buffer[index..<(index + length)])
                packets.append(MQTTFrame(header: buffer[cursor], body: body))
                cursor = index + length
            }
            return packets
        }
    }
}
