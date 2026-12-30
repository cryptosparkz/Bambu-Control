import Foundation
import XCTest
@testable import BambuControl

final class FinishTimeTests: XCTestCase {
    private var noon: Date {
        Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    }

    private func printing(_ progress: Int, _ minutes: Int, at date: Date) -> PrinterStatus {
        var s = PrinterStatus()
        s.state = .printing
        s.updatedAt = date
        s.hasProgress = true
        s.progress = progress
        s.hasRemainingTime = true
        s.remainingMinutes = minutes
        return s
    }

    private func summary(_ reports: [(Slot, PrinterStatus)], at now: Date,
                         mode: MenuInfo = .percent, names: Bool = true) -> String {
        MenuSummary(reports: reports, configured: true, info: mode, names: names, now: now).title
    }

    func testEachPrinterShowsItsOwnLocalClockBesideProgress() {
        let start = noon
        let a = printing(68, 32, at: start)
        let b = printing(22, 108, at: start)
        let first = start.addingTimeInterval(32 * 60).formatted(date: .omitted, time: .shortened)
        let second = start.addingTimeInterval(108 * 60).formatted(date: .omitted, time: .shortened)
        let jobs: [(Slot, PrinterStatus)] = [(.p2s, a), (.h2d, b)]
        let title = "P2S 68% → \(first)  ·  H2D 22% → \(second)"
        XCTAssertEqual(summary(jobs, at: start), title)
        XCTAssertEqual(summary(jobs, at: start.addingTimeInterval(90)), title)
        XCTAssertEqual(summary(jobs, at: start, names: false), "68% → \(first)  ·  22% → \(second)")
        XCTAssertEqual(summary([(.h2d, b)], at: start), "H2D 22% → \(second)")

        let mini = printing(83, 9, at: start)
        let third = start.addingTimeInterval(9 * 60).formatted(date: .omitted, time: .shortened)
        XCTAssertEqual(summary(jobs + [(.a1Mini, mini)], at: start), title + "  ·  A1 mini 83% → \(third)")
    }

    func testSpeedReportsDoNotChangeDisplayedProgressOrFinishTimes() {
        let start = noon
        var job = printing(68, 32, at: start)
        let jobs: [(Slot, PrinterStatus)] = [(.p2s, job), (.h2d, job)]
        let expected = MenuInfo.allCases.map { summary(jobs, at: start, mode: $0) }
        for level in SpeedLevel.allCases {
            job.hasSpeed = true
            job.speed = level
            job.speedPercent = level.percent
            let updated: [(Slot, PrinterStatus)] = [(.p2s, job), (.h2d, job)]
            XCTAssertEqual(MenuInfo.allCases.map { summary(updated, at: start, mode: $0) }, expected)
        }
    }

    func testOnlyValidActiveEstimatesAreShown() {
        let start = noon
        var a = printing(68, 32, at: start)
        let b = printing(22, 35, at: start)
        let time = start.addingTimeInterval(35 * 60).formatted(date: .omitted, time: .shortened)
        let expected = "P2S 68%  ·  H2D 22% → \(time)"
        a.state = .paused
        XCTAssertEqual(summary([(.p2s, a), (.h2d, b)], at: start), expected)
        a.state = .printing
        a.hasRemainingTime = false
        XCTAssertEqual(summary([(.p2s, a), (.h2d, b)], at: start), expected)
        a.hasRemainingTime = true
        a.remainingMinutes = 0
        XCTAssertEqual(summary([(.p2s, a), (.h2d, b)], at: start), expected)
        a.state = .finished
        XCTAssertEqual(summary([(.p2s, a), (.h2d, b)], at: start), "H2D 22% → \(time)")
    }

    func testOvernightFinishesIdentifyTheDay() throws {
        let cal = Calendar.current
        let late = try XCTUnwrap(cal.date(bySettingHour: 23, minute: 50, second: 0, of: noon))
        let job = printing(74, 30, at: late)
        let end = try XCTUnwrap(job.estimatedEnd)
        let time = end.formatted(date: .omitted, time: .shortened)
        XCTAssertEqual(Format.finish(end, now: late), "tomorrow \(time)")
        let dayAndTime = end.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        XCTAssertEqual(summary([(.p2s, job)], at: late), "P2S 74% → \(dayAndTime)")
        XCTAssertEqual(summary([(.p2s, job)], at: end.addingTimeInterval(-60)), "P2S 74% → \(time)")
        let nextWeek = try XCTUnwrap(cal.date(byAdding: .day, value: 7, to: late))
        XCTAssertEqual(Format.finish(nextWeek, now: late), nextWeek.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
    }

    func testExistingMenuPreferencesAndShorterOptions() {
        let start = noon
        let reports: [(Slot, PrinterStatus)] = [(.h2d, printing(65, 15, at: start))]
        let time = start.addingTimeInterval(15 * 60).formatted(date: .omitted, time: .shortened)
        XCTAssertEqual(MenuInfo(rawValue: "Percentage"), .percent)
        XCTAssertEqual(MenuInfo(rawValue: "Both"), .both)
        XCTAssertEqual(summary(reports, at: start, mode: .percentOnly), "H2D 65%")
        XCTAssertEqual(summary(reports, at: start, mode: .time), "H2D 15m")
        XCTAssertEqual(summary(reports, at: start, mode: .both), "H2D 65% → \(time) 15m")
        XCTAssertEqual(summary(reports, at: start, mode: .icon), "")
    }
}
