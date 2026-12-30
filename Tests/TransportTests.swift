import XCTest
@testable import BambuControl

/// No sockets, credentials, real serials, or printer operations. All data stays in memory.
final class TransportTests: XCTestCase {
    private let p2s = PrinterConfig(host: "192.168.1.101", serial: "22EUNITTESTA", name: "P2S", modelCode: "N7")
    private let h2d = PrinterConfig(host: "192.168.1.102", serial: "094UNITTESTB", name: "H2D", modelCode: "O1D")

    func testAnnouncementIsALocalHintOnly() throws {
        let raw = [
            "NOTIFY * HTTP/1.1", "NT: urn:bambulab-com:device:3dprinter:1",
            "USN: 22eunittesta", "Location: 192.168.1.102", "DevName.bambu.com: Workshop",
            "DevModel.bambu.com: N7-V2", "DevConnect.bambu.com: cloud", "", ""
        ].joined(separator: "\r\n")
        let device = try XCTUnwrap(DiscoveredPrinter.parse(raw, sender: p2s.host))
        XCTAssertEqual(device.host, p2s.host)
        XCTAssertEqual(device.serial, p2s.serial)
        XCTAssertEqual(device.modelName, "P2S")
        XCTAssertEqual(device.connectMode, "cloud")
        XCTAssertNil(DiscoveredPrinter.parse(raw, sender: "203.0.113.4"))
        XCTAssertNil(DiscoveredPrinter.parse(raw.replacingOccurrences(of: "22eunittesta", with: "22etest/#"), sender: p2s.host))
        XCTAssertNil(DiscoveredPrinter.parse(raw.replacingOccurrences(of: "bambulab", with: "unrelated"), sender: p2s.host))
    }

    func testEachMQTTSessionHasItsOwnTopicsAndNoRetainedReports() {
        XCTAssertEqual(p2s.requestTopic, "device/22EUNITTESTA/request")
        XCTAssertEqual(h2d.requestTopic, "device/094UNITTESTB/request")
        let report = Data(#"{"print":{"gcode_state":"IDLE"}}"#.utf8)
        let topic = Data([0, UInt8(p2s.reportTopic.utf8.count)]) + Data(p2s.reportTopic.utf8)
        let frame = MQTTFrame(header: 0x30, body: topic + report)
        XCTAssertEqual(frame.report(for: p2s)?.payload, report)
        XCTAssertNil(frame.report(for: h2d))
        XCTAssertNil(MQTTFrame(header: 0x31, body: frame.body).report(for: p2s))
        XCTAssertNil(MQTTFrame(header: 0x30, body: Data([0, 30, 0])).report(for: p2s))
        let acknowledged = MQTTFrame(header: 0x32, body: topic + Data([0, 1]) + report)
        XCTAssertEqual(acknowledged.report(for: p2s)?.acknowledgement, Data([0, 1]))
        XCTAssertEqual(acknowledged.report(for: p2s)?.payload, report)
    }

    func testMQTTFrameBoundariesAndMalformedLengths() throws {
        let frames = [MQTTFrame(header: 0x20, body: Data([0, 0])),
                      MQTTFrame(header: 0x30, body: Data(repeating: 42, count: 16_384)),
                      MQTTFrame(header: 0xD0, body: Data())]
        let stream = frames.reduce(Data()) { $0 + $1.encoded }
        for split in [0, 1, 3, 4, 5, 6, 7, 8, stream.count - 2, stream.count - 1] {
            var reader = MQTTFrame.Reader()
            let parsed = try reader.append(stream.prefix(split)) + reader.append(stream.dropFirst(split))
            XCTAssertEqual(parsed, frames)
        }
        var malformed = MQTTFrame.Reader()
        XCTAssertThrowsError(try malformed.append(Data([0x30, 0xff, 0xff, 0xff, 0xff])))
        var huge = MQTTFrame.Reader()
        XCTAssertThrowsError(try huge.append(Data([0x30, 0xff, 0xff, 0xff, 0x7f])))
    }

    func testControlEncodingAndFirmwareGates() throws {
        var status = PrinterStatus()
        status.is3DPrint = true
        status.state = .printing
        status.hasSpeed = true
        XCTAssertNil(PrinterRequest.encode(.pause, for: status, sequence: 1))
        status.controlPolicyReported = true
        status.controlsLocked = false
        func body(_ action: PrinterAction) throws -> [String: Any] {
            let packets = try XCTUnwrap(PrinterRequest.encode(action, for: status, sequence: 47))
            XCTAssertEqual(packets.count, 1)
            let data = try XCTUnwrap(packets.first)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
            XCTAssertEqual(Array(json.keys), ["print"])
            let sectionBody = try XCTUnwrap(json["print"])
            XCTAssertEqual(sectionBody["sequence_id"] as? String, "47")
            return sectionBody
        }
        XCTAssertEqual(try body(.pause)["command"] as? String, "pause")
        XCTAssertEqual(try body(.stop)["command"] as? String, "stop")
        XCTAssertEqual(try body(.speed(.sport))["param"] as? String, "3")
        status.state = .paused
        XCTAssertEqual(try body(.resume)["command"] as? String, "resume")
        status.is3DPrint = false
        XCTAssertNil(PrinterRequest.encode(.stop, for: status, sequence: 2))
    }

    func testOneLightActionAddressesOnlyReportedLampsThatNeedChanging() throws {
        let left = "chamber_light", right = "chamber_light2"
        let cases: [(Bool?, Bool?, String, [String])] = [
            (false, nil, "on", [left]), (true, nil, "off", [left]),
            (nil, false, "on", [right]), (nil, true, "off", [right]),
            (false, false, "on", [left, right]), (true, true, "off", [left, right]),
            (true, false, "off", [left]), (false, true, "off", [right])
        ]
        for (first, second, mode, nodes) in cases {
            var status = PrinterStatus()
            status.chamberLightOn = first
            status.chamberLight2On = second
            let lights = try XCTUnwrap(ChamberLights(status))
            XCTAssertEqual(lights.isOn, mode == "off")
            let packets = try XCTUnwrap(PrinterRequest.encode(.lights(lights), for: status, sequence: 95))
            XCTAssertEqual(packets.count, nodes.count)
            var addressed = [String]()
            for (index, packet) in packets.enumerated() {
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: packet) as? [String: [String: Any]])
                XCTAssertEqual(Array(json.keys), ["system"])
                let body = try XCTUnwrap(json["system"])
                XCTAssertEqual(body["command"] as? String, "ledctrl")
                XCTAssertEqual(body["led_mode"] as? String, mode)
                XCTAssertEqual(body["sequence_id"] as? String, String(95 + index))
                addressed.append(try XCTUnwrap(body["led_node"] as? String))
            }
            XCTAssertEqual(addressed.sorted(), nodes.sorted())
        }
    }

    func testStaleOrDisappearingLightsProduceNoPayload() throws {
        var status = PrinterStatus()
        status.chamberLightOn = false
        status.chamberLight2On = true
        let action = PrinterAction.lights(try XCTUnwrap(ChamberLights(status)))
        // Still on in aggregate, but the other lamp has changed since rendering.
        status.chamberLightOn = true
        XCTAssertNil(PrinterRequest.encode(action, for: status, sequence: 71))
        status.chamberLightOn = nil
        XCTAssertNil(PrinterRequest.encode(action, for: status, sequence: 71))
        status.chamberLight2On = nil
        XCTAssertNil(PrinterRequest.encode(action, for: status, sequence: 71))
    }
}
