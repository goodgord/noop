import XCTest
@testable import Strand

/// The Coach context starts with today's date. Without it the model guessed the weekday and year from
/// the dated rows and got both wrong. The expected strings are the output of the standalone Swift
/// oracle, also pinned in Kotlin `AiCoachTodayLineTest`.
final class AICoachTodayLineTests: XCTestCase {

    private func line(_ ts: TimeInterval, _ zone: String) -> String {
        AICoachEngine.todayLine(now: Date(timeIntervalSince1970: ts), timeZone: TimeZone(identifier: zone)!)
    }

    private let tail = "A row dated today is still in progress, so its effort, steps and energy are partial."

    func testDateWeekdayTimeAndOffset() {
        XCTAssertEqual(line(1797629640, "Australia/Sydney"),
                       "Today is Saturday 19 December 2026, local time 08:34 (UTC+11:00). " + tail)
        XCTAssertEqual(line(1797629640, "UTC"),
                       "Today is Friday 18 December 2026, local time 21:34 (UTC+00:00). " + tail)
        XCTAssertEqual(line(1797629640, "America/Los_Angeles"),
                       "Today is Friday 18 December 2026, local time 13:34 (UTC-08:00). " + tail)
        XCTAssertEqual(line(1735689599, "Europe/London"),
                       "Today is Tuesday 31 December 2024, local time 23:59 (UTC+00:00). " + tail)
        XCTAssertEqual(line(1709164800, "Asia/Kolkata"),
                       "Today is Thursday 29 February 2024, local time 05:30 (UTC+05:30). " + tail)
    }
}
