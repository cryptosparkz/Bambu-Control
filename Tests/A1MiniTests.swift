import Foundation
import XCTest
@testable import BambuControl

/// Offline reports only. The synthetic A1 mini fixture follows Bambu Bar's
/// shared/ModelReports/N1.json, including placeholders for absent sensors.
final class A1MiniTests: XCTestCase {
    private let miniSerial = "030TESTDEVICE"

    private func fixture(_ slot: Slot = .a1Mini) throws -> ReportDocument {
        // Keep the filename in sync with the Mac installer's NativeCheck.
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures").appendingPathComponent(slot.rawValue + ".json")
        let data = try Data(contentsOf: file)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var doc = ReportDocument()
        XCTAssertTrue(doc.apply(json))
        XCTAssertTrue(doc.hasFullReport)
        return doc
    }

    private func mini(_ doc: ReportDocument) -> PrinterStatus {
        ReportParser.status(from: doc, hms: .shared, serial: miniSerial)
    }

    func testSerialAndAliasesIdentifyOnlyTheMini() throws {
        let slot = Slot.a1Mini
        XCTAssertEqual(slot.rawValue, "A1 mini")
        XCTAssertEqual(slot.code, "N1")
        let model = try XCTUnwrap(PrinterModel.find(code: "", serial: miniSerial))
        XCTAssertEqual(model.code, slot.code)
        XCTAssertEqual(model.name, slot.rawValue)
        XCTAssertTrue(model.usesAMSLite)
        XCTAssertFalse(model.isEnclosed)
        XCTAssertEqual(model.nozzleCount, 1)
        XCTAssertEqual(model.storage, .sdCard)
        XCTAssertEqual(model.buildVolumeText, "180 × 180 × 180 mm")
        for code in ["N1", "A04", "A12"] {
            XCTAssertEqual(PrinterModel.find(code: code), model)
            XCTAssertEqual(PrinterModel.find(code: code, serial: "22ETESTDEVICE")?.code, "N7")
            XCTAssertEqual(PrinterModel.find(code: code, serial: "094TESTDEVICE")?.code, "O1D")
        }
        XCTAssertEqual(PrinterModel.find(code: "N7", serial: miniSerial), model)
        for serial in ["039TESTDEVICE", "22ETESTDEVICE", "094TESTDEVICE", "030", "030TEST/#"] {
            XCTAssertFalse(slot.accepts(serial), serial)
        }
    }

    func testThreeNativeFixturesCanBeDisplayedTogether() throws {
        let devices: [(Slot, String)] = [(.p2s, "22ETESTDEVICE"), (.h2d, "094TESTDEVICE"), (.a1Mini, miniSerial)]
        var reports: [(Slot, PrinterStatus)] = []
        for (slot, serial) in devices {
            XCTAssertEqual(Slot.allCases.filter { $0.accepts(serial) }, [slot])
            let status = ReportParser.status(from: try fixture(slot), hms: .shared, serial: serial)
            XCTAssertTrue(status.hasLayer && status.hasProgress && status.hasRemainingTime)
            XCTAssertEqual(status.secondNozzle != nil, slot == .h2d)
            reports.append((slot, status))
        }
        let summary = MenuSummary(reports: reports, configured: true, info: .percentOnly, names: true)
        XCTAssertEqual(summary.title, "P2S 64%  ·  H2D 50%  ·  A1 mini 50%")
    }

    func testLegacyReadingsExcludePlaceholderSensors() throws {
        let doc = try fixture()
        let s = mini(doc)
        XCTAssertEqual(s.state, .printing)
        XCTAssertTrue(s.is3DPrint)
        XCTAssertEqual(s.layerText, "120 / 240")
        XCTAssertEqual(s.remainingMinutes, 60)
        XCTAssertEqual(s.estimatedEnd, s.updatedAt.addingTimeInterval(3600))
        XCTAssertNil(s.startedAt)
        XCTAssertTrue(s.hasNozzle && s.hasBed && s.hasSpeed)
        XCTAssertEqual(s.nozzle, Temperature(current: 220, target: 220))
        XCTAssertEqual(s.nozzleDiameter, 0.4)
        XCTAssertEqual(s.bed, Temperature(current: 55, target: 55))
        XCTAssertEqual(s.speed, .standard)
        XCTAssertEqual(s.speedPercent, 100)
        XCTAssertEqual(s.hasSDCard, true)
        XCTAssertEqual(s.partFan, 87)
        XCTAssertEqual(s.heatbreakFan, 100)
        XCTAssertNil(s.chamber)
        XCTAssertNil(s.auxFan)
        XCTAssertNil(s.exhaustFan)
        XCTAssertNil(s.chamberLight2On)

        var unfiltered = ReportParser.status(from: doc, hms: .shared)
        unfiltered.fit(to: PrinterModel.find(code: "A04"))
        XCTAssertNil(unfiltered.chamber)
        XCTAssertNil(unfiltered.auxFan)
        XCTAssertNil(unfiltered.exhaustFan)
        XCTAssertEqual(unfiltered.chamberLightOn, true)
    }

    func testAMSLiteAndActiveTrayChanges() throws {
        var doc = try fixture()
        let s = mini(doc)
        XCTAssertEqual(s.ams.count, 1)
        let unit = try XCTUnwrap(s.ams.first)
        XCTAssertEqual(unit.kind, .lite)
        XCTAssertNil(unit.temperature)
        XCTAssertNil(unit.humidity)
        XCTAssertNil(unit.humidityLevel)
        XCTAssertEqual(unit.spools.map(\.label), ["A1", "A2", "A3", "A4"])
        XCTAssertEqual(unit.spools.map(\.isLoaded), [true, true, true, false])
        XCTAssertEqual(s.activeSpool?.label, "A2")
        XCTAssertEqual(s.activeSpool?.material, "PLA")
        XCTAssertEqual(s.activeSpool?.color, "2176D2FF")
        XCTAssertNil(s.activeSpool?.remain)
        doc.apply(["print": ["ams": ["tray_now": "2"]]])
        XCTAssertEqual(mini(doc).activeSpool?.material, "PETG")
        doc.apply(["print": ["ams": ["tray_now": "255"]]])
        XCTAssertNil(mini(doc).activeSpoolID)
    }

    func testMiniDefaultsToLiteOnlyWhenTheUnitTypeIsMissing() throws {
        var doc = ReportDocument()
        let unit = ["id": "0", "humidity": "5", "humidity_raw": "28", "temp": "31.5"]
        doc.apply(["print": ["msg": 0, "gcode_state": "RUNNING", "ams": ["ams": [unit]]]])
        let inferred = try XCTUnwrap(mini(doc).ams.first)
        XCTAssertEqual(inferred.kind, .lite)
        XCTAssertNil(inferred.humidity)
        XCTAssertNil(inferred.humidityLevel)
        XCTAssertNil(inferred.temperature)
        XCTAssertEqual(ReportParser.status(from: doc, hms: .shared, serial: "22ETESTDEVICE").ams.first?.kind, .ams)

        doc.apply(["print": ["ams": ["ams": [["id": "0", "info": "1003"]]]]])
        let explicit = try XCTUnwrap(mini(doc).ams.first)
        XCTAssertEqual(explicit.kind, .pro2)
        XCTAssertEqual(explicit.humidity, 28)
        XCTAssertEqual(explicit.temperature, 31.5)
    }

    func testMiniWithoutAMSDoesNotInventAnAttachedUnit() throws {
        var doc = try fixture()
        doc.apply(["print": ["msg": 0, "gcode_state": "RUNNING",
                               "vt_tray": ["id": "254", "tray_type": "PLA"]]])
        let s = mini(doc)
        XCTAssertTrue(s.ams.isEmpty)
        XCTAssertNil(s.activeSpoolID)
        XCTAssertEqual(s.externalSpool?.material, "PLA")
    }

    func testStorageErrorUsesTheMiniSDCardMessage() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let catalog = HMSCatalog(catalogURL: root.appendingPathComponent("Resources/hms_en.json"))
        let text = try XCTUnwrap(catalog.errorText("0500402E", model: "030"))
        XCTAssertTrue(text.contains("SD card"))
        XCTAssertNotEqual(text, catalog.errorText("0500402E", model: "22E"))
        var doc = try fixture()
        doc.apply(["print": ["print_error": 0x0500402E]])
        let issue = ReportParser.status(from: doc, hms: catalog, serial: miniSerial).issues.first
        XCTAssertEqual(issue?.id, "0500_402E")
        XCTAssertEqual(issue?.message, text)
    }

    func testSingleLightRequiresCurrentReportedState() throws {
        var doc = try fixture()
        let s = mini(doc)
        let lights = try XCTUnwrap(ChamberLights(s))
        XCTAssertFalse(lights.hasBoth)
        let packets = try XCTUnwrap(PrinterRequest.encode(.lights(lights), for: s, sequence: 12))
        XCTAssertEqual(packets.count, 1)
        let packet = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(packets.first)) as? [String: [String: Any]])
        XCTAssertEqual(packet["system"]?["led_node"] as? String, "chamber_light")
        XCTAssertEqual(packet["system"]?["led_mode"] as? String, "off")
        doc.apply(["print": ["lights_report": [["node": "chamber_light", "mode": "off"]]]])
        XCTAssertTrue(lights.confirmed(by: mini(doc)))
        XCTAssertNil(PrinterRequest.encode(.lights(lights), for: mini(doc), sequence: 13))
        doc.apply(["print": ["lights_report": []]])
        XCTAssertNil(ChamberLights(mini(doc)))
    }

    func testMiniFlag3PolicyOnFirmwareWithoutFun() throws {
        var doc = try fixture()
        // The upstream N1 sample and a cloud-mode A1 mini both require signed commands.
        for flag in [221855, 8863, 90783] {
            doc.apply(["print": ["flag3": flag]])
            let status = mini(doc)
            XCTAssertTrue(status.controlPolicyReported && status.controlsLocked)
            XCTAssertFalse(status.allowsPrintControls(cloud: false))
            XCTAssertNotNil(ChamberLights(status))
        }
        doc.apply(["print": ["flag3": 90767]])
        XCTAssertTrue(mini(doc).allowsSpeedControl(cloud: false))
        XCTAssertFalse(mini(doc).allowsPrintControls(cloud: true))
        XCTAssertFalse(ReportParser.status(from: doc, hms: .shared, serial: "22ETESTDEVICE").controlPolicyReported)
        XCTAssertFalse(ReportParser.status(from: doc, hms: .shared, serial: "094TESTDEVICE").controlPolicyReported)

        doc.apply(["print": ["fun": "", "mc_percent": 65]])
        XCTAssertTrue(mini(doc).allowsPrintControls(cloud: false))
        doc.apply(["print": ["fun": "20000000"]])
        XCTAssertFalse(mini(doc).allowsPrintControls(cloud: false))
        doc.apply(["print": ["fun": "00000000", "flag3": 90783]])
        XCTAssertFalse(mini(doc).allowsPrintControls(cloud: false))
    }

    func testAmbiguousMiniPoliciesKeepControlsHidden() throws {
        var doc = try fixture()
        let invalid: [Any] = [0, 1, -1, 65536.5, true, NSNull(), "65536x", "4295032832"]
        for flag in invalid {
            doc.apply(["print": ["flag3": flag]])
            XCTAssertFalse(mini(doc).allowsPrintControls(cloud: false))
        }
        for fun in ["1", "bad-policy", " ", "1234567"] {
            doc.apply(["print": ["fun": fun, "flag3": 65536]])
            XCTAssertFalse(mini(doc).allowsPrintControls(cloud: false))
        }
    }

    func testPrintActionsRequireReportedPermissionAndMatchingTarget() throws {
        var doc = try fixture()
        XCTAssertFalse(mini(doc).controlPolicyReported)
        let actions: [PrinterAction] = [.pause, .stop, .speed(.silent)]
        for action in actions {
            XCTAssertNil(PrinterRequest.encode(action, for: mini(doc), sequence: 1))
        }
        doc.apply(["print": ["fun": "00000000"]])
        var monitor = JobMonitor(serial: miniSerial)
        _ = monitor.update(mini(doc))
        let target = monitor.target
        for action in actions {
            XCTAssertTrue(monitor.permits(action, for: target, cloud: false))
            XCTAssertFalse(monitor.permits(action, for: target, cloud: true))
            for other in ["22ETESTDEVICE", "094TESTDEVICE"] {
                let wrong = Target(serial: other, generation: target.generation)
                XCTAssertFalse(monitor.permits(action, for: wrong, cloud: false))
            }
        }
        doc.apply(["print": ["gcode_state": "PAUSE"]])
        XCTAssertTrue(PrinterAction.resume.allowed(by: mini(doc)))
        doc.apply(["print": ["fun": "20000000"]])
        XCTAssertNil(PrinterRequest.encode(.resume, for: mini(doc), sequence: 2))
        doc.apply(["print": ["fun": "00000000", "job_attr": 34]])
        XCTAssertFalse(mini(doc).is3DPrint)
        XCTAssertNil(PrinterRequest.encode(.resume, for: mini(doc), sequence: 3))
    }
}
