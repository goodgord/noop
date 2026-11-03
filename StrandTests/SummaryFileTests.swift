import XCTest
import WhoopStore
@testable import Strand

/// The pure half of the Backup & Sync summary file (`SummaryFile`): when a build may run, which days
/// the file covers, and that its encoding is stable, so an unchanged file is never rewritten.
final class SummaryFileTests: XCTestCase {

    private let sydney = TimeZone(identifier: "Australia/Sydney")!

    // MARK: - Interval

    func testFirstBuildIsAlwaysDue() {
        XCTAssertTrue(SummaryFile.isDue(nowMs: 1_000, lastBuiltMs: 0))
    }

    func testBuildWaitsFifteenMinutes() {
        let last = 10_000_000
        XCTAssertFalse(SummaryFile.isDue(nowMs: last + SummaryFile.minIntervalMs - 1, lastBuiltMs: last))
        XCTAssertTrue(SummaryFile.isDue(nowMs: last + SummaryFile.minIntervalMs, lastBuiltMs: last))
    }

    func testClockMovedBackwardsIsDue() {
        XCTAssertTrue(SummaryFile.isDue(nowMs: 5_000, lastBuiltMs: 9_000_000))
    }

    // MARK: - Window

    func testWindowCountsTodayInLocalDays() {
        // 27 Oct 2026 09:30 in Sydney (UTC+11) is 26 Oct 22:30 UTC.
        let now = Date(timeIntervalSince1970: 1_793_053_800)
        let w = SummaryFile.window(now: now, timeZone: sydney)
        XCTAssertEqual(w.toDay, "2026-10-27")
        XCTAssertEqual(w.fromDay, "2026-09-23")   // 35 days, counting today
        // Local midnight at the start of 23 Sep (UTC+10 before daylight saving began on 4 Oct).
        XCTAssertEqual(w.fromTs, 1_790_085_600)
        // Local midnight at the start of 20 Oct, 8 days counting today.
        XCTAssertEqual(w.hrFromTs, 1_792_414_800)
    }

    // MARK: - Encoding

    private func extract(recovery: Double) -> SummaryExtract {
        let empty = SummaryTable(columns: ["id"], rows: [])
        return SummaryExtract(
            dailyMetric: SummaryTable(columns: ["deviceId", "day", "recovery"],
                                      rows: [[.text("my-whoop-noop"), .text("2026-10-27"), .double(recovery)]]),
            metricSeries: empty, sleepSession: empty, workout: empty, appleDaily: empty,
            hrMinute: empty, device: empty, pairedDevice: empty)
    }

    private func encode(recovery: Double, at seconds: TimeInterval) throws -> (file: Data, contentHash: String) {
        let now = Date(timeIntervalSince1970: seconds)
        return try SummaryFile.encode(extract: extract(recovery: recovery),
                                      window: SummaryFile.window(now: now, timeZone: sydney),
                                      profile: .init(age: 52, weightKg: nil),
                                      app: .init(version: "12.1.0", build: "438"),
                                      timeZone: sydney, generatedAt: now)
    }

    func testHashIgnoresGeneratedAtButNotTheData() throws {
        let a = try encode(recovery: 51, at: 1_793_053_800)
        let b = try encode(recovery: 51, at: 1_793_053_860)
        let c = try encode(recovery: 52, at: 1_793_053_800)
        XCTAssertNotEqual(a.file, b.file, "the generatedAt stamp differs")
        XCTAssertEqual(a.contentHash, b.contentHash)
        XCTAssertNotEqual(a.contentHash, c.contentHash)
    }

    func testFileShape() throws {
        let file = try encode(recovery: 51, at: 1_793_053_800).file
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: file) as? [String: Any])
        XCTAssertEqual(json["format"] as? String, "noop-summary")
        XCTAssertEqual(json["version"] as? Int, 1)
        XCTAssertEqual(json["generatedAt"] as? String, "2026-10-27T09:30:00+11:00")
        XCTAssertEqual(json["timeZone"] as? String, "Australia/Sydney")
        let profile = try XCTUnwrap(json["profile"] as? [String: Any])
        XCTAssertEqual(profile["age"] as? Int, 52)
        XCTAssertNil(profile["weightKg"], "an unset weight is left out")
        let tables = try XCTUnwrap(json["tables"] as? [String: Any])
        XCTAssertEqual(Set(tables.keys), ["dailyMetric", "metricSeries", "sleepSession", "workout",
                                          "appleDaily", "hrMinute", "device", "pairedDevice"])
        let daily = try XCTUnwrap(tables["dailyMetric"] as? [String: Any])
        XCTAssertEqual(daily["columns"] as? [String], ["deviceId", "day", "recovery"])
        let row = try XCTUnwrap((daily["rows"] as? [[Any]])?.first)
        XCTAssertEqual(row[2] as? Double, 51)
    }

    func testFnvMatchesTheReferenceValues() {
        XCTAssertEqual(SummaryFile.fnv1a64Hex(Data()), "cbf29ce484222325")
        XCTAssertEqual(SummaryFile.fnv1a64Hex(Data("a".utf8)), "af63dc4c8601ec8c")
    }
}
