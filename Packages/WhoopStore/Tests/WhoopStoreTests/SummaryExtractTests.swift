import XCTest
import GRDB
@testable import WhoopStore

final class SummaryExtractTests: XCTestCase {

    private let fromDay = "2026-10-01"
    private let fromTs = 1_790_000_000
    private let hrFromTs = 1_790_499_960  // a whole minute

    private func seededStore() async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        try await store.seedForSummary(fromTs: fromTs, hrFromTs: hrFromTs)
        return store
    }

    func testDayTablesKeepOnlyDaysFromTheStartDay() async throws {
        let x = try await seededStore().summaryExtract(fromDay: fromDay, fromTs: fromTs, hrFromTs: hrFromTs)
        let dayCol = try XCTUnwrap(x.dailyMetric.columns.firstIndex(of: "day"))
        XCTAssertEqual(x.dailyMetric.rows.map { $0[dayCol] }, [.text("2026-10-01"), .text("2026-10-02")])
        XCTAssertEqual(x.metricSeries.columns, ["deviceId", "day", "key", "value"])
        XCTAssertEqual(x.metricSeries.rows, [[.text("my-whoop-noop"), .text("2026-10-02"),
                                              .text("sleep_performance"), .double(81.5)]])
        XCTAssertEqual(x.appleDaily.rows.count, 1)
    }

    func testDailyMetricCarriesEveryStoreColumn() async throws {
        let store = try await seededStore()
        let x = try await store.summaryExtract(fromDay: fromDay, fromTs: fromTs, hrFromTs: hrFromTs)
        let storeColumns = try await store.columnNamesForTest(table: "dailyMetric")
        XCTAssertEqual(Set(x.dailyMetric.columns), Set(storeColumns))
        let recovery = try XCTUnwrap(x.dailyMetric.columns.firstIndex(of: "recovery"))
        XCTAssertEqual(x.dailyMetric.rows.last?[recovery], .double(83))
        XCTAssertEqual(x.dailyMetric.rows.first?[recovery], .null)
    }

    func testSleepAndWorkoutLeaveOutAppOnlyAndTypedColumns() async throws {
        let x = try await seededStore().summaryExtract(fromDay: fromDay, fromTs: fromTs, hrFromTs: hrFromTs)
        XCTAssertFalse(x.sleepSession.columns.contains("motionJSON"))
        XCTAssertFalse(x.sleepSession.columns.contains("sleepStateJSON"))
        XCTAssertTrue(x.sleepSession.columns.contains("stagesJSON"))
        XCTAssertFalse(x.workout.columns.contains("notes"))
        XCTAssertTrue(x.workout.columns.contains("zonesJSON"))
        // One sleep session ends before fromTs and one workout starts before it: both are left out.
        XCTAssertEqual(x.sleepSession.rows.count, 1)
        XCTAssertEqual(x.workout.rows.count, 1)
    }

    func testHeartRateIsAMeanPerMinuteForRegisteredStrapsOnly() async throws {
        let x = try await seededStore().summaryExtract(fromDay: fromDay, fromTs: fromTs, hrFromTs: hrFromTs)
        XCTAssertEqual(x.hrMinute.columns, ["deviceId", "ts", "bpm"])
        // 60 and 70 in the first minute average to 65; the second minute holds one sample. The sample
        // before hrFromTs and the one from an unregistered id are left out.
        XCTAssertEqual(x.hrMinute.rows, [
            [.text("my-whoop"), .int(Int64(hrFromTs)), .double(65)],
            [.text("my-whoop"), .int(Int64(hrFromTs + 60)), .double(80)],
        ])
    }

    func testNonFiniteDoubleEncodesAsNull() throws {
        let data = try JSONEncoder().encode([SummaryValue.double(.nan), .double(1.5), .null, .int(3), .text("a")])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"[null,1.5,null,3,"a"]"#)
    }
}

private extension WhoopStore {
    func seedForSummary(fromTs: Int, hrFromTs: Int) throws {
        try syncWrite { db in
            try db.execute(sql: "INSERT INTO device (id, name, lastSeen) VALUES ('my-whoop', 'WHOOP', ?)",
                           arguments: [hrFromTs])
            try db.execute(sql: """
                INSERT INTO pairedDevice (id, brand, model, sourceKind, capabilities, status, addedAt, lastSeenAt)
                VALUES ('apple-health', 'Apple', 'Apple Watch', 'healthkit', 'hr', 'ACTIVE', 1, 2)
                """)
            for (day, recovery) in [("2026-09-30", 50.0), ("2026-10-01", nil), ("2026-10-02", 83.0)] {
                try db.execute(sql: "INSERT INTO dailyMetric (deviceId, day, recovery) VALUES ('my-whoop-noop', ?, ?)",
                               arguments: [day, recovery])
            }
            try db.execute(sql: """
                INSERT INTO metricSeries (deviceId, day, key, value) VALUES
                ('my-whoop-noop', '2026-09-30', 'sleep_performance', 70),
                ('my-whoop-noop', '2026-10-02', 'sleep_performance', 81.5)
                """)
            try db.execute(sql: """
                INSERT INTO appleDaily (deviceId, day, vo2max) VALUES
                ('apple-health', '2026-09-29', 42), ('apple-health', '2026-10-02', 43)
                """)
            try db.execute(sql: """
                INSERT INTO sleepSession (deviceId, startTs, endTs, stagesJSON, motionJSON) VALUES
                ('my-whoop-noop', ?, ?, '[]', '[1,2,3]'), ('my-whoop-noop', ?, ?, '[]', '[1,2,3]')
                """, arguments: [fromTs - 30_000, fromTs - 1, fromTs, fromTs + 20_000])
            try db.execute(sql: """
                INSERT INTO workout (deviceId, startTs, endTs, sport, source, zonesJSON, notes) VALUES
                ('apple-health', ?, ?, 'Golf', 'apple-health', '{}', 'private'),
                ('apple-health', ?, ?, 'HIIT', 'apple-health', '{}', 'private')
                """, arguments: [fromTs - 3_600, fromTs - 1, fromTs + 100, fromTs + 1_900])
            for (id, ts, bpm) in [("my-whoop", hrFromTs - 1, 50), ("my-whoop", hrFromTs, 60),
                                  ("my-whoop", hrFromTs + 30, 70), ("my-whoop", hrFromTs + 60, 80),
                                  ("stray-id", hrFromTs, 90)] {
                try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES (?, ?, ?)",
                               arguments: [id, ts, bpm])
            }
        }
    }
}
