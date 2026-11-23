import XCTest
@testable import Conduite

final class NotificationScheduleTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        c.locale = Locale(identifier: "fr_FR")
        c.firstWeekday = 2
        return c
    }

    private func date(_ iso: String) -> Date {
        let f = ISO8601DateFormatter()
        f.timeZone = TimeZone(identifier: "Europe/Paris")
        f.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
        return f.date(from: iso)!
    }

    func testWeeklySummaryIsNextSundayAtSix() {
        // mercredi 12 novembre 2025
        let next = NotificationSchedule.nextWeeklySummary(after: date("2025-11-12T10:00:00"), calendar: calendar)!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: next)
        XCTAssertEqual(parts.weekday, 1, "dimanche")
        XCTAssertEqual(parts.day, 16)
        XCTAssertEqual(parts.hour, 18)
        XCTAssertEqual(parts.minute, 0)
    }

    func testWeeklySummaryAfterSundayEveningJumpsToNextWeek() {
        let next = NotificationSchedule.nextWeeklySummary(after: date("2025-11-16T19:00:00"), calendar: calendar)!
        XCTAssertEqual(calendar.component(.day, from: next), 23)
    }

    func testMonthlySummaryIsLastDayOfMonthAtSix() {
        let next = NotificationSchedule.nextMonthlySummary(after: date("2025-11-12T10:00:00"), calendar: calendar)!
        let parts = calendar.dateComponents([.month, .day, .hour], from: next)
        XCTAssertEqual(parts.month, 11)
        XCTAssertEqual(parts.day, 30)
        XCTAssertEqual(parts.hour, 18)
    }

    func testMonthlySummaryRollsOverOnceThePastEveningHasPassed() {
        let next = NotificationSchedule.nextMonthlySummary(after: date("2025-11-30T20:00:00"), calendar: calendar)!
        XCTAssertEqual(calendar.component(.month, from: next), 12)
        XCTAssertEqual(calendar.component(.day, from: next), 31)
    }

    func testMonthlySummaryHandlesFebruary() {
        let next = NotificationSchedule.nextMonthlySummary(after: date("2026-02-10T08:00:00"), calendar: calendar)!
        XCTAssertEqual(calendar.component(.day, from: next), 28)
    }
}
