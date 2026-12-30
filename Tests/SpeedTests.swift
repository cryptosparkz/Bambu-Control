import XCTest
@testable import BambuControl

final class SpeedTests: XCTestCase {
    private let serials = ["22ETESTDEVICE", "094TESTDEVICE", "030TESTDEVICE"]

    private func report(_ overrides: [String: Any] = [:]) -> ReportDocument {
        let fields: [String: Any] = [
            "msg": 0, "command": "push_status", "gcode_state": "RUNNING", "task_id": "A",
            "job_attr": 18, "fun": "60029FD183FF9CB7", "spd_lvl": 2, "spd_mag": 100
        ]
        var document = ReportDocument()
        document.apply(["print": fields.merging(overrides) { _, new in new }])
        return document
    }

    private func status(_ document: ReportDocument, _ serial: String) -> PrinterStatus {
        ReportParser.status(from: document, hms: .shared, serial: serial)
    }

    func testAllProfilesEncodeAndRoundTripOnAllModels() throws {
        let profiles: [(SpeedLevel, Int, String, Int)] = [
            (.silent, 1, "Silent", 50), (.standard, 2, "Standard", 100),
            (.sport, 3, "Sport", 124), (.ludicrous, 4, "Ludicrous", 166)
        ]
        XCTAssertEqual(SpeedLevel.allCases, profiles.map { $0.0 })
        for (level, wire, name, percent) in profiles {
            XCTAssertEqual(level.rawValue, wire)
            XCTAssertEqual(level.title, name)
            XCTAssertEqual(level.percent, percent)
            let action = PrinterAction.speed(level)
            for serial in serials {
                let initial = level == .standard ? report(["spd_lvl": 1, "spd_mag": 50]) : report()
                let packets = try XCTUnwrap(PrinterRequest.encode(action, for: status(initial, serial), sequence: 47))
                XCTAssertEqual(packets.count, 1)
                let packet = try JSONDecoder().decode([String: [String: String]].self, from: XCTUnwrap(packets.first))
                XCTAssertEqual(packet, ["print": ["command": "print_speed", "param": String(wire), "sequence_id": "47"]])

                let updated = status(report(["spd_lvl": wire, "spd_mag": percent]), serial)
                XCTAssertTrue(updated.hasSpeed)
                XCTAssertEqual(updated.speed, level)
                XCTAssertEqual(updated.speedPercent, percent)
                XCTAssertTrue(action.confirmed(by: updated))
                XCTAssertNil(PrinterRequest.encode(action, for: updated, sequence: 48))
            }
        }
    }

    func testEncodingRequiresAnUnlockedRunning3DPrint() {
        let action = PrinterAction.speed(.sport)
        for serial in serials {
            for state in ["IDLE", "PAUSE", "PREPARE", "FINISH", "FAILED", "FUTURE_STATE"] {
                let current = status(report(["gcode_state": state]), serial)
                XCTAssertNil(PrinterRequest.encode(action, for: current, sequence: 1), state)
                XCTAssertFalse(PrinterAction.speed(.standard).confirmed(by: current), state)
            }
            let unsupported: [[String: Any]] = [
                ["fun": "60029FD1A3FF9CB7"], ["fun": "invalid"], ["job_attr": 34],
                ["job_attr": true], ["job_attr": 18.5]
            ]
            for fields in unsupported {
                let current = status(report(fields), serial)
                XCTAssertNil(PrinterRequest.encode(action, for: current, sequence: 1), "\(fields)")
            }
        }
    }

    func testTargetMustMatchPrinterJobAndConnection() {
        let action = PrinterAction.speed(.sport)
        for serial in serials {
            var monitor = JobMonitor(serial: serial)
            _ = monitor.update(status(report(), serial))
            let original = monitor.target
            XCTAssertTrue(monitor.permits(action, for: original, cloud: false))
            for otherSerial in serials where otherSerial != serial {
                let other = Target(serial: otherSerial, generation: original.generation)
                XCTAssertFalse(monitor.permits(action, for: other, cloud: false))
            }
            XCTAssertFalse(monitor.permits(action, for: original, cloud: true))

            let replacement = status(report(["task_id": "B"]), serial)
            _ = monitor.update(replacement)
            XCTAssertFalse(monitor.permits(action, for: original, cloud: false))
            let next = monitor.target
            XCTAssertTrue(monitor.permits(action, for: next, cloud: false))
            _ = monitor.disconnect()
            XCTAssertFalse(monitor.permits(action, for: next, cloud: false))
            _ = monitor.update(replacement)
            XCTAssertFalse(monitor.permits(action, for: next, cloud: false))
            XCTAssertTrue(monitor.permits(action, for: monitor.target, cloud: false))
        }
    }

    func testOnlyReportedLevelConfirmsChange() {
        let action = PrinterAction.speed(.sport)
        for serial in serials {
            var document = report()
            XCTAssertFalse(document.apply(["print": [
                "command": "print_speed", "result": "success", "param": "3", "sequence_id": "47", "spd_lvl": 3
            ]]))
            XCTAssertFalse(action.confirmed(by: status(document, serial)))
            document.apply(["print": ["spd_mag": "124"]])
            let percentageOnly = status(document, serial)
            XCTAssertEqual(percentageOnly.speedPercent, 124)
            XCTAssertFalse(action.confirmed(by: percentageOnly))
            document.apply(["print": ["spd_lvl": "3"]])
            XCTAssertTrue(action.confirmed(by: status(document, serial)))
        }
    }

    func testChangingLevelDropsOldPercentageUntilReported() {
        var document = report()
        document.apply(["print": ["spd_lvl": "2"]])
        XCTAssertEqual(status(document, serials[0]).speedPercent, 100)
        document.apply(["print": ["spd_lvl": 4]])
        let changed = status(document, serials[0])
        XCTAssertEqual(changed.speed, .ludicrous)
        XCTAssertNil(changed.speedPercent)
        document.apply(["print": ["spd_mag": 165]])
        XCTAssertEqual(status(document, serials[0]).speedPercent, 165)
    }

    func testNewJobDeltasClearPreviousSpeedAndUnavailableLevelCannotConfirmStandard() {
        for serial in serials {
            for finished in [false, true] {
                var document = report()
                if finished { document.apply(["print": ["gcode_state": "FINISH"]]) }
                document.apply(["print": ["gcode_state": "RUNNING", "task_id": finished ? "A" : "B", "job_attr": 18]])
                let current = status(document, serial)
                XCTAssertFalse(current.hasSpeed)
                XCTAssertNil(current.speedPercent)
                XCTAssertFalse(PrinterAction.speed(.standard).confirmed(by: current))
                XCTAssertNil(PrinterRequest.encode(.speed(.sport), for: current, sequence: 1))
            }
        }
    }

    func testRejectsMalformedSpeedFieldsFromJSON() throws {
        for raw in ["true", "false", "2.75", "\"2.75\"", "null", "-1", "0", "1001"] {
            let bytes = Data(#"{"print":{"spd_lvl":\#(raw),"spd_mag":\#(raw)}}"#.utf8)
            var document = report()
            document.apply(try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any]))
            let current = status(document, serials[1])
            XCTAssertFalse(current.hasSpeed, raw)
            XCTAssertNil(current.speedPercent, raw)
            XCTAssertNil(PrinterRequest.encode(.speed(.sport), for: current, sequence: 1), raw)
        }
    }
}
