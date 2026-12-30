import XCTest
@testable import BambuControl

final class PolicyTests: XCTestCase {
    private func active(_ remaining: Int = 40, progress: Int = 12) -> PrinterStatus {
        var s = PrinterStatus()
        s.state = .printing
        s.taskID = "A"
        s.hasProgress = true
        s.progress = progress
        s.hasRemainingTime = true
        s.remainingMinutes = remaining
        s.controlPolicyReported = true
        s.controlsLocked = false
        s.is3DPrint = true
        s.hasSpeed = true
        return s
    }

    func testRejectsPublicAmbiguousAndMalformedEndpoints() {
        for address in ["10.12.4.8", "192.168.0.10", "172.16.0.8", "172.31.250.44", "169.254.1.2"] {
            XCTAssertTrue(LAN.isAddress(address), address)
        }
        for address in ["127.0.0.1", "172.32.0.1", "192.0.2.1", "1.2.3.4", "10.0.0.010", "10.1",
                        "10.0.0.9:1234", "10.0.0.-1", "10.0.0.256", "10.0..8", "printer.local", ""] {
            XCTAssertFalse(LAN.isAddress(address), address)
        }
        XCTAssertTrue(Slot.h2d.accepts("094TESTDEVICE"))
        XCTAssertTrue(Slot.p2s.accepts("22ETESTDEVICE"))
        XCTAssertFalse(Slot.p2s.accepts("094TESTDEVICE"))
        XCTAssertFalse(Slot.h2d.accepts("094OTHER/+/XYZ"))
    }

    func testStopAuthorizationExpiresOnJobAndConnectionChanges() {
        var p2s = JobMonitor(serial: "22ETESTA")
        var h2d = JobMonitor(serial: "094TESTB")
        _ = p2s.update(active())
        _ = h2d.update(active())
        let requested = p2s.target
        XCTAssertTrue(p2s.permits(.stop, for: requested, cloud: false))
        XCTAssertFalse(h2d.permits(.stop, for: requested, cloud: false))
        _ = p2s.update(active(32, progress: 20))
        XCTAssertTrue(p2s.permits(.stop, for: requested, cloud: false))
        var replacement = active()
        replacement.taskID = "B"
        _ = p2s.update(replacement)
        XCTAssertFalse(p2s.permits(.stop, for: requested, cloud: false))
        let next = p2s.target
        XCTAssertEqual(p2s.disconnect(), [.disconnected])
        XCTAssertNil(p2s.status)
        XCTAssertEqual(p2s.disconnect(), [])
        _ = p2s.update(replacement)
        XCTAssertFalse(p2s.permits(.stop, for: next, cloud: false))
    }

    func testDashboardHidesOnlyUnavailablePrintControls() throws {
        var s = active()
        s.chamberLightOn = false
        let lights = PrinterAction.lights(try XCTUnwrap(ChamberLights(s)))
        func check(print: Bool, speed: Bool, cloud: Bool = false) {
            XCTAssertEqual(s.allowsPrintControls(cloud: cloud), print)
            XCTAssertEqual(s.allowsSpeedControl(cloud: cloud), speed)
            let actions: [PrinterAction] = [.pause, .resume, .stop]
            XCTAssertEqual(actions.contains { $0.allowed(by: s, cloud: cloud) }, print)
            XCTAssertEqual(SpeedLevel.allCases.contains {
                PrinterAction.speed($0).allowed(by: s, cloud: cloud)
            }, speed)
            XCTAssertTrue(lights.allowed(by: s, cloud: cloud))
        }
        check(print: true, speed: true)
        check(print: false, speed: false, cloud: true)
        s.controlsLocked = true
        check(print: false, speed: false)
        s.controlsLocked = false
        s.controlPolicyReported = false
        check(print: false, speed: false)
        s.controlPolicyReported = true
        s.is3DPrint = false
        check(print: false, speed: false)
        s.is3DPrint = true
        s.hasSpeed = false
        check(print: true, speed: false)
        s.hasSpeed = true
        for state in [JobState.preparing, .paused, .idle, .finished, .failed, .unknown] {
            s.state = state
            check(print: state == .preparing || state == .paused, speed: false)
        }
    }

    func testFirmwareAndStateGates() throws {
        var s = active()
        XCTAssertTrue(PrinterAction.pause.allowed(by: s))
        XCTAssertFalse(PrinterAction.resume.allowed(by: s))
        XCTAssertTrue(PrinterAction.speed(.sport).allowed(by: s))
        XCTAssertFalse(PrinterAction.speed(.standard).allowed(by: s))
        XCTAssertNil(ChamberLights(s))
        s.state = .paused
        XCTAssertTrue(PrinterAction.resume.allowed(by: s))
        XCTAssertFalse(PrinterAction.speed(.sport).allowed(by: s))
        XCTAssertTrue(PrinterAction.pause.confirmed(by: s))
        s.chamberLightOn = false
        let lights = PrinterAction.lights(try XCTUnwrap(ChamberLights(s)))
        for action in [PrinterAction.pause, .resume, .stop, .speed(.silent)] {
            s.controlPolicyReported = false
            XCTAssertFalse(action.allowed(by: s))
            s.controlPolicyReported = true
            XCTAssertFalse(action.allowed(by: s, cloud: true))
            s.controlsLocked = true
            XCTAssertFalse(action.allowed(by: s))
            XCTAssertTrue(lights.allowed(by: s))
            XCTAssertTrue(lights.allowed(by: s, cloud: true))
            s.controlsLocked = false
            s.is3DPrint = false
            XCTAssertFalse(action.allowed(by: s))
            s.is3DPrint = true
        }
    }

    func testLightConfirmationRequiresEveryOriginallyReportedLamp() throws {
        var s = PrinterStatus()
        XCTAssertNil(ChamberLights(s))
        s.chamberLightOn = false
        s.chamberLight2On = false
        let turnOn = PrinterAction.lights(try XCTUnwrap(ChamberLights(s)))
        XCTAssertTrue(turnOn.allowed(by: s))
        XCTAssertFalse(turnOn.confirmed(by: s))
        s.chamberLightOn = true
        XCTAssertFalse(turnOn.allowed(by: s))
        XCTAssertFalse(turnOn.confirmed(by: s))
        let turnOff = PrinterAction.lights(try XCTUnwrap(ChamberLights(s)))
        s.chamberLight2On = true
        XCTAssertTrue(turnOn.confirmed(by: s))
        XCTAssertFalse(turnOff.allowed(by: s))
        s.chamberLight2On = nil
        XCTAssertFalse(turnOn.confirmed(by: s))
        s.chamberLightOn = false
        XCTAssertFalse(turnOff.confirmed(by: s))
        let single = PrinterAction.lights(try XCTUnwrap(ChamberLights(s)))
        s.chamberLight2On = false
        XCTAssertTrue(turnOff.confirmed(by: s))
        XCTAssertFalse(single.allowed(by: s))
        s.chamberLight2On = nil
        s.chamberLightOn = true
        XCTAssertTrue(single.confirmed(by: s))
    }

    func testIdenticalLampStatesOnTwoPrintersStillRequireSeparateTargets() throws {
        var p2s = JobMonitor(serial: "22ETESTA")
        var h2d = JobMonitor(serial: "094TESTB")
        var status = active()
        status.chamberLightOn = false
        _ = p2s.update(status)
        _ = h2d.update(status)
        let action = PrinterAction.lights(try XCTUnwrap(ChamberLights(status)))
        let a = p2s.target, b = h2d.target
        XCTAssertTrue(p2s.permits(action, for: a, cloud: false))
        XCTAssertTrue(h2d.permits(action, for: b, cloud: true))
        XCTAssertFalse(p2s.permits(action, for: b, cloud: false))
        XCTAssertFalse(h2d.permits(action, for: a, cloud: false))
        status.chamberLight2On = true
        _ = h2d.update(status)
        XCTAssertFalse(h2d.permits(action, for: b, cloud: false))
        XCTAssertTrue(p2s.permits(action, for: a, cloud: false))
        _ = p2s.disconnect()
        XCTAssertFalse(p2s.permits(action, for: a, cloud: false))
        status.chamberLight2On = nil
        _ = p2s.update(status)
        XCTAssertFalse(p2s.permits(action, for: a, cloud: false))
        XCTAssertTrue(p2s.permits(action, for: p2s.target, cloud: false))
    }

    func testConnectingToAnActivePrintDoesNotInventAStartTime() {
        for serial in ["22ETESTDEVICE", "094TESTDEVICE"] {
            var monitor = JobMonitor(serial: serial)
            var report = active(25)
            _ = monitor.update(report)
            XCTAssertNil(monitor.status?.startedAt)
            XCTAssertEqual(monitor.status?.estimatedEnd, report.updatedAt.addingTimeInterval(25 * 60))
            report.startedAt = report.updatedAt.addingTimeInterval(-600)
            _ = monitor.update(report)
            XCTAssertEqual(monitor.status?.startedAt, report.startedAt)
            _ = monitor.disconnect()
            _ = monitor.update(active(20))
            XCTAssertNil(monitor.status?.startedAt)
            XCTAssertEqual(monitor.status?.remainingMinutes, 20)
        }
    }

    func testThresholdOncePerJobWithoutInitialOrReconnectionFlood() {
        var m = JobMonitor(serial: "A")
        XCTAssertEqual(m.update(active(11)), [])
        XCTAssertEqual(m.update(active(9)), [.tenMinutes])
        XCTAssertEqual(m.update(active(12)), [])
        XCTAssertEqual(m.update(active(10)), [])
        _ = m.disconnect()
        XCTAssertEqual(m.update(active(8)), [])
        var next = active(30)
        next.taskID = "B"
        XCTAssertEqual(m.update(next), [])
        next.remainingMinutes = 10
        XCTAssertEqual(m.update(next), [.tenMinutes])
        next.state = .finished
        XCTAssertEqual(m.update(next), [.completed])
        XCTAssertEqual(m.update(next), [])
    }

    func testPauseRunoutErrorAndCancel() {
        var m = JobMonitor(serial: "A")
        var s = active()
        _ = m.update(s)
        s.state = .paused
        s.stageID = 6
        XCTAssertEqual(m.update(s), [.paused, .runout])
        s.issues = [.init(id: "TEST", severity: .fatal, message: "Fixture", wikiURL: nil)]
        XCTAssertEqual(m.update(s), [.error])
        XCTAssertEqual(m.update(s), [])
        s.canceled = true
        s.state = .failed
        XCTAssertEqual(m.update(s), [])
        _ = m.update(active())
        s.canceled = false
        s.stageID = nil
        s.issues = []
        XCTAssertEqual(m.update(s), [.failed])
    }

    func testUnknownStatesDoNotConfirmAStopOrClaimReadiness() {
        var s = active()
        s.state = JobState(gcodeState: "FUTURE_STATE")
        XCTAssertEqual(s.headline, "Unknown")
        XCTAssertFalse(PrinterAction.stop.allowed(by: s))
        XCTAssertFalse(PrinterAction.stop.confirmed(by: s))
        s.state = JobState(gcodeState: "IDLE")
        XCTAssertTrue(PrinterAction.stop.confirmed(by: s))
    }

    func testPrintNamesStayOutOfCardsMenusAndNotifications() {
        var s = active(8)
        s.fileName = "PrivateFile.gcode.3mf"
        s.jobName = "PrivateJob"
        for state in [JobState.preparing, .printing, .paused, .finished, .failed, .idle, .unknown] {
            s.state = state
            if state != .idle && state != .unknown { XCTAssertNil(s.cardHint) }
            var visible = [s.headline, s.cardHint ?? "", s.detailText]
            for info in MenuInfo.allCases {
                visible.append(MenuSummary(reports: [(.p2s, s), (.h2d, s)], configured: true,
                                           info: info, names: true).title)
            }
            visible += AlertKind.allCases.map { $0.notificationBody(for: s) }
            XCTAssertFalse(visible.contains { $0.contains("Private") })
        }
        XCTAssertEqual(AlertKind.tenMinutes.notificationBody(for: s), "About 8m left.")
        s.stageID = 6
        XCTAssertEqual(AlertKind.paused.notificationBody(for: s), "Filament ran out")
        XCTAssertEqual(AlertKind.completed.notificationBody(for: s), "")
    }

    func testHiddenPrintNamesStillInvalidateOldControls() {
        var monitor = JobMonitor(serial: "094TESTDEVICE")
        var s = active()
        s.fileName = "First.3mf"
        _ = monitor.update(s)
        let first = monitor.target
        s.fileName = "Second.3mf"
        _ = monitor.update(s)
        XCTAssertFalse(monitor.permits(.stop, for: first, cloud: false))
        let second = monitor.target
        s.jobName = "Different job"
        _ = monitor.update(s)
        XCTAssertFalse(monitor.permits(.stop, for: second, cloud: false))
        XCTAssertTrue(monitor.permits(.stop, for: monitor.target, cloud: false))
    }

    func testMenuAndPresentationUseReportedFields() {
        var s = active()
        s.hasProgress = false
        XCTAssertEqual(MenuSummary(reports: [(.p2s, s)], configured: true, info: .percent, names: true).title, "")
        let both: [(Slot, PrinterStatus)] = [(.p2s, active()), (.h2d, active(18, progress: 66))]
        XCTAssertEqual(MenuSummary(reports: both, configured: true, info: .percentOnly, names: true).title, "P2S 12%  ·  H2D 66%")
        XCTAssertTrue(MenuSummary(reports: [], configured: true, info: .both, names: true).offline)
        XCTAssertEqual(MenuSummary(reports: both, configured: true, info: .icon, names: true).title, "")
        XCTAssertEqual(s.layerText, "—")
        s.stageID = 7
        XCTAssertEqual(s.headline, "Heating")
        s.state = .paused
        XCTAssertFalse(s.heating)
    }
}
