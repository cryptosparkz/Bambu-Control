import Foundation
import XCTest
@testable import BambuControl

final class TelemetryTests: XCTestCase {
    private let testDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    private lazy var hms = HMSCatalog(catalogURL: testDir.deletingLastPathComponent()
        .appendingPathComponent("Resources/hms_en.json"))

    // Trimmed, sanitized Bambu Bar fixtures. P2S uses the captured p2s-sample pushall;
    // H2D uses the generated O1D model report. These files are never packaged with the app.
    private func fixture(_ model: String) throws -> ReportDocument {
        let file = testDir.appendingPathComponent("Fixtures/\(model).json")
        let data = try Data(contentsOf: file)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var document = ReportDocument()
        XCTAssertTrue(document.apply(json))
        XCTAssertTrue(document.hasFullReport)
        return document
    }

    private func status(_ fields: [String: Any], serial: String = "094TESTDEVICE") -> PrinterStatus {
        var document = ReportDocument()
        document.apply(["print": fields])
        return ReportParser.status(from: document, hms: hms, serial: serial)
    }

    func testLightButtonRespectsTheReportingModelAndIgnoresOtherLEDs() throws {
        let payload: [String: Any] = [
            "gcode_state": "IDLE",
            "lights_report": [
                ["node": "chamber_light", "mode": "off"],
                ["node": "chamber_light2", "mode": "on"],
                ["node": "work_light", "mode": "on"]
            ]
        ]
        let p2s = try XCTUnwrap(ChamberLights(status(payload, serial: "22ETESTDEVICE")))
        XCTAssertFalse(p2s.hasBoth)
        XCTAssertTrue(p2s.desired)
        let h2d = try XCTUnwrap(ChamberLights(status(payload, serial: "094TESTDEVICE")))
        XCTAssertTrue(h2d.hasBoth)
        XCTAssertFalse(h2d.desired)
        XCTAssertNil(ChamberLights(status(["lights_report": [["node": "work_light", "mode": "on"]]])))
    }

    func testP2SCapturedReport() throws {
        let document = try fixture("P2S")
        let s = ReportParser.status(from: document, hms: hms, serial: "22ETESTDEVICE")
        XCTAssertEqual(s.state, .printing)
        XCTAssertEqual(s.fileName, "Example print")
        XCTAssertEqual(s.progress, 64)
        XCTAssertEqual(s.layer, 170)
        XCTAssertEqual(s.totalLayers, 305)
        XCTAssertEqual(s.remainingMinutes, 62)
        XCTAssertEqual(s.estimatedEnd, s.updatedAt.addingTimeInterval(62 * 60))
        XCTAssertTrue(s.hasProgress && s.hasLayer && s.hasTotalLayers && s.hasRemainingTime)
        XCTAssertTrue(s.hasNozzle && s.hasBed && s.hasSpeed)
        XCTAssertEqual(s.speed, .standard)
        XCTAssertEqual(s.speedPercent, 100)
        XCTAssertEqual(s.nozzle, Temperature(current: 254, target: 255))
        XCTAssertEqual(s.nozzleDiameter, 0.4)
        XCTAssertNil(s.secondNozzle)
        XCTAssertEqual(s.bed, Temperature(current: 70, target: 70))
        XCTAssertEqual(s.chamber, 47)
        XCTAssertNil(s.chamberTarget)
        XCTAssertEqual(s.chamberLightOn, true)
        XCTAssertNil(s.chamberLight2On)
        XCTAssertEqual(s.liveViewEnabled, false)
        XCTAssertTrue(s.controlsLocked)
        XCTAssertTrue(s.controlPolicyReported)
        XCTAssertTrue(s.is3DPrint)
        let unit = try XCTUnwrap(s.ams.first)
        XCTAssertEqual(unit.kind, .pro2)
        XCTAssertEqual(unit.humidity, 16)
        XCTAssertEqual(unit.temperature, 38.4)
        XCTAssertEqual(unit.spools.count, 4)
        XCTAssertEqual(unit.spools[0].gramsLeft, 410)
        XCTAssertEqual(s.activeSpool?.label, "A4")
        XCTAssertEqual(s.activeSpool?.material, "PETG")
        XCTAssertEqual(s.activeSpool?.color, "FFFFFFFF")
        XCTAssertNil(s.activeSpool?.remain)
    }

    func testH2DDualNozzlesAndDelta() throws {
        var doc = try fixture("H2D")
        let first = ReportParser.status(from: doc, hms: hms, serial: "094TESTDEVICE")
        XCTAssertTrue(first.is3DPrint)
        XCTAssertTrue(first.controlPolicyReported)
        XCTAssertFalse(first.controlsLocked)
        XCTAssertEqual(first.fileName, "Fixture.gcode.3mf")
        XCTAssertEqual(first.progress, 50)
        XCTAssertEqual(first.layer, 120)
        XCTAssertEqual(first.totalLayers, 240)
        XCTAssertEqual(first.remainingMinutes, 60)
        XCTAssertEqual(first.nozzle, Temperature(current: 220, target: 220))
        XCTAssertEqual(first.secondNozzle, Temperature(current: 170, target: 170))
        XCTAssertEqual(first.leftNozzleInUse, false)
        XCTAssertEqual(first.chamberLight2On, true)
        XCTAssertNil(first.leftNozzleDiameter)
        XCTAssertEqual(first.rightNozzleDiameter, 0.4)
        XCTAssertEqual(first.activeSpoolID, 2)
        let next: [String: Any] = [
            "extruder": ["state": 18, "info": [["id": 1, "temp": (215 << 16) + 207, "snow": 1]]],
            "nozzle": ["info": [["id": 1, "diameter": "0.6"]]],
            "ctc": ["info": ["temp": (55 << 16) + 33]]
        ]
        doc.apply(["print": ["device": next, "lights_report": [["node": "chamber_light2", "mode": "off"]]]])
        let second = ReportParser.status(from: doc, hms: hms, serial: "094TESTDEVICE")
        XCTAssertEqual(second.secondNozzle, Temperature(current: 207, target: 215))
        XCTAssertEqual(second.nozzle, first.nozzle)
        XCTAssertEqual(second.leftNozzleInUse, true)
        XCTAssertEqual(second.leftNozzleDiameter, 0.6)
        XCTAssertEqual(second.rightNozzleDiameter, 0.4)
        XCTAssertEqual(second.nozzleDiameter, 0.6)
        XCTAssertEqual(second.chamber, 33)
        XCTAssertEqual(second.chamberTarget, 55)
        XCTAssertEqual(second.activeSpoolID, 1)
        XCTAssertEqual(second.chamberLightOn, true)
        XCTAssertEqual(second.chamberLight2On, false)
    }

    func testDryerTimerUpdatesDoNotChangeFilamentReadings() throws {
        for (model, serial) in [("P2S", "22ETESTDEVICE"), ("H2D", "094TESTDEVICE")] {
            var doc = try fixture(model)
            let initial = ReportParser.status(from: doc, hms: hms, serial: serial)
            XCTAssertFalse(initial.ams.isEmpty)
            for minutes in [85, 30, 0] {
                let unit: [String: Any] = ["id": "0", "dry_time": minutes]
                doc.apply(["print": ["ams": ["ams": [unit]]]])
                let updated = ReportParser.status(from: doc, hms: hms, serial: serial)
                XCTAssertEqual(updated.ams, initial.ams)
                XCTAssertEqual(updated.activeSpoolID, initial.activeSpoolID)
            }
        }
    }

    func testMultipleAMSUnitsAndFullReportReplacement() throws {
        var doc = try fixture("H2D")
        let extra: [String: Any] = [
            "id": "128", "info": "1004", "dry_time": 77, "humidity_raw": "32", "temp": "54.2",
            "tray": [["id": "0", "tray_type": "ABS", "tray_color": "0022FFFF", "remain": 34, "tray_weight": "500"]]
        ]
        let update: [String: Any] = [
            "ams": ["ams": [extra], "tray_exist_bits": "1000F"],
            "device": ["extruder": ["info": [["id": 0, "snow": 128 << 8]]]]
        ]
        doc.apply(["print": update])
        let s = ReportParser.status(from: doc, hms: hms)
        XCTAssertEqual(s.ams.count, 2)
        XCTAssertEqual(s.ams.last?.kind, .ht)
        XCTAssertEqual(s.ams.last?.humidity, 32)
        XCTAssertEqual(s.ams.last?.temperature, 54.2)
        XCTAssertEqual(s.activeSpool?.material, "ABS")
        XCTAssertEqual(s.activeSpool?.gramsLeft, 170)
        XCTAssertEqual(s.activeSpool?.color, "0022FFFF")
        XCTAssertFalse(doc.apply(["print": ["command": "pause", "result": "success", "mc_percent": 100]]))
        XCTAssertEqual(ReportParser.status(from: doc, hms: hms).progress, 50)
        doc.apply(["print": ["msg": "0", "gcode_state": "IDLE"]])
        let idle = ReportParser.status(from: doc, hms: hms)
        XCTAssertTrue(idle.ams.isEmpty)
        XCTAssertNil(idle.activeSpoolID)
        XCTAssertNil(idle.chamber)
        XCTAssertTrue(idle.controlsLocked)
        doc.reset()
        XCTAssertFalse(doc.hasFullReport)
        XCTAssertTrue(doc.print.isEmpty)
    }

    func testNewSpoolDoesNotInheritPreviousRFIDOrQuantity() throws {
        var doc = try fixture("H2D")
        let tray = ["id": "2", "tray_type": "PETG", "tray_color": "7A45DAFF"]
        let unit: [String: Any] = ["id": "0", "tray": [tray]]
        doc.apply(["print": ["ams": ["ams": [unit]]]])
        let s = ReportParser.status(from: doc, hms: hms)
        XCTAssertEqual(s.activeSpool?.material, "PETG")
        XCTAssertEqual(s.activeSpool?.color, "7A45DAFF")
        XCTAssertEqual(s.activeSpool?.isBambu, false)
        XCTAssertNil(s.activeSpool?.weight)
        XCTAssertNil(s.activeSpool?.remain)
        XCTAssertNil(s.activeSpool?.brand)
    }

    func testUnknownAndInvalidMeasurementsRemainUnavailable() {
        let unknown = status(["gcode_state": "RUNNING", "mc_percent": -1, "mc_remaining_time": "nan",
                              "layer_num": "1e300", "total_layer_num": 0, "spd_lvl": 6, "gcode_start_time": "0",
                              "nozzle_temper": "inf", "bed_temper": 21.5,
                              "lights_report": [["node": "chamber_light"]]])
        XCTAssertFalse(unknown.hasProgress || unknown.hasRemainingTime || unknown.hasLayer || unknown.hasTotalLayers)
        XCTAssertFalse(unknown.hasNozzle || unknown.hasSpeed)
        XCTAssertTrue(unknown.hasBed)
        XCTAssertFalse(unknown.bed.hasTarget)
        XCTAssertNil(unknown.chamberLightOn)
        XCTAssertNil(unknown.startedAt)
        XCTAssertNil(unknown.estimatedEnd)
        XCTAssertTrue(unknown.controlsLocked)
        XCTAssertFalse(unknown.controlPolicyReported)
        let validZero = status(["gcode_state": "PREPARE", "mc_percent": 0, "layer_num": 0, "mc_remaining_time": 0])
        XCTAssertTrue(validZero.hasProgress && validZero.hasRemainingTime && validZero.hasLayer)
    }

    func testControlEvidenceAndNonPrintingTools() {
        for bad in ["", "0x", "0", "0xAA00", "N/A", "3ZZZZ00000", "1.5"] {
            let s = status(["fun": bad])
            XCTAssertFalse(s.controlPolicyReported)
            XCTAssertTrue(s.controlsLocked)
        }
        XCTAssertTrue(status(["fun": "AABBCCDD1122334420000000"]).controlsLocked)
        XCTAssertFalse(status(["fun": "AABBCCDD1122334400000000"]).controlsLocked)
        XCTAssertTrue(status(["gcode_state": "RUNNING"], serial: "22ETESTDEVICE").is3DPrint)
        XCTAssertFalse(status(["gcode_state": "RUNNING"]).is3DPrint)
        XCTAssertTrue(status(["3D": ["total_layer_num": 100]]).is3DPrint)
        XCTAssertFalse(status(["job_attr": 34, "3D": ["total_layer_num": 100]]).is3DPrint)
        XCTAssertFalse(status(["job_attr": 18, "2D": ["cur_stage": ["state": 1]]]).is3DPrint)
        XCTAssertFalse(status(["job_attr": 18, "device": ["ext_tool": ["mount": 1]]]).is3DPrint)
        XCTAssertFalse(status(["job_attr": 18, "stg_cur": 43]).is3DPrint)
    }

    func testIssueAndRunoutDetection() throws {
        let s = status(["gcode_state": "PAUSE", "hms": [["attr": 0x07002300, "code": 0x00020001]]])
        let issue = try XCTUnwrap(s.issues.first)
        XCTAssertEqual(issue.id, "HMS_0700_2300_0002_0001")
        XCTAssertEqual(issue.severity, .serious)
        XCTAssertTrue(issue.message.localizedCaseInsensitiveContains("run out"))
        XCTAssertTrue(s.filamentRunout)
        for code in [0x03008004, 0x07018011, 0x18018011] {
            XCTAssertTrue(status(["print_error": code]).filamentRunout)
        }
        XCTAssertTrue(status(["gcode_state": "PAUSE", "stg_cur": 6]).filamentRunout)
        XCTAssertFalse(status(["hms": [["attr": 0x07002300, "code": 0x00030002]]]).filamentRunout)
        let canceled = status(["gcode_state": "FAILED", "print_error": 0x0300400C])
        XCTAssertTrue(canceled.canceled)
        XCTAssertTrue(canceled.issues.isEmpty)
    }

    func testNewJobCannotInheritMeasurementsOrToolType() {
        var doc = ReportDocument()
        let start = Int(Date().timeIntervalSince1970) - 800
        doc.apply(["print": ["msg": 0, "gcode_state": "RUNNING", "task_id": "A", "gcode_start_time": String(start),
                              "mc_percent": 88, "job_attr": 18, "layer_num": 425, "total_layer_num": 530]])
        XCTAssertEqual(ReportParser.status(from: doc, hms: hms).startedAt, Date(timeIntervalSince1970: Double(start)))
        doc.apply(["print": ["task_id": "B", "gcode_state": "PREPARE"]])
        let next = ReportParser.status(from: doc, hms: hms, serial: "094TESTDEVICE")
        XCTAssertEqual(next.taskID, "B")
        XCTAssertFalse(next.hasProgress || next.hasLayer || next.hasTotalLayers || next.is3DPrint)
        XCTAssertNil(next.startedAt)
    }
}
