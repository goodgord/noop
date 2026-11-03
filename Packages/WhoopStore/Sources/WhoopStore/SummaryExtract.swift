import Foundation
import GRDB

/// One SQLite value in a summary table. Only the four storage classes the summary tables hold; a BLOB
/// (none of the extracted columns store one) is written as null rather than failing the extract.
public enum SummaryValue: Equatable, Sendable, Encodable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)

    init(_ dbValue: DatabaseValue) {
        switch dbValue.storage {
        case .null, .blob: self = .null
        case .int64(let v): self = .int(v)
        case .double(let v): self = .double(v)
        case .string(let v): self = .text(v)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .int(let v): try c.encode(v)
        // JSON has no NaN or infinity. A stored non-finite double is written as null.
        case .double(let v): if v.isFinite { try c.encode(v) } else { try c.encodeNil() }
        case .text(let v): try c.encode(v)
        }
    }
}

/// A table as column names plus rows of values in the same order. Compact, and a reader can load it
/// straight back into a SQLite table of the same shape.
public struct SummaryTable: Equatable, Sendable, Encodable {
    public let columns: [String]
    public let rows: [[SummaryValue]]

    public init(columns: [String], rows: [[SummaryValue]]) {
        self.columns = columns
        self.rows = rows
    }
}

/// The recent slice of the store that the summary file carries (docs/SUMMARY_FILE.md).
///
/// Each table keeps the store's own column names, so a script that already queries a NOOP backup can
/// load these into SQLite and keep its queries. Columns that are large and only used inside the app
/// (`sleepSession.motionJSON` and `sleepStateJSON`) are left out, and so is `workout.notes`, which is
/// free text the user typed.
public struct SummaryExtract: Equatable, Sendable {
    public let dailyMetric: SummaryTable
    public let metricSeries: SummaryTable
    public let sleepSession: SummaryTable
    public let workout: SummaryTable
    public let appleDaily: SummaryTable
    /// Mean heart rate per minute for each strap, from `hrSample`.
    public let hrMinute: SummaryTable
    public let device: SummaryTable
    public let pairedDevice: SummaryTable

    public init(dailyMetric: SummaryTable, metricSeries: SummaryTable, sleepSession: SummaryTable,
                workout: SummaryTable, appleDaily: SummaryTable, hrMinute: SummaryTable,
                device: SummaryTable, pairedDevice: SummaryTable) {
        self.dailyMetric = dailyMetric
        self.metricSeries = metricSeries
        self.sleepSession = sleepSession
        self.workout = workout
        self.appleDaily = appleDaily
        self.hrMinute = hrMinute
        self.device = device
        self.pairedDevice = pairedDevice
    }

    /// Tables in the order the file writes them.
    public var namedTables: [(String, SummaryTable)] {
        [("dailyMetric", dailyMetric), ("metricSeries", metricSeries), ("sleepSession", sleepSession),
         ("workout", workout), ("appleDaily", appleDaily), ("hrMinute", hrMinute),
         ("device", device), ("pairedDevice", pairedDevice)]
    }
}

extension WhoopStore {

    /// Read the summary tables. Day-keyed tables are read from `fromDay` (yyyy-MM-dd) on, sleep
    /// sessions that end at or after `fromTs`, workouts that start at or after `fromTs`, and heart rate
    /// from `hrFromTs` on. Every query is bounded by those limits, and the heart-rate query walks the
    /// `hrSample` primary key one strap at a time, so the cost does not grow with the whole history.
    public func summaryExtract(fromDay: String, fromTs: Int, hrFromTs: Int) async throws -> SummaryExtract {
        try syncRead { db in
            func table(_ sql: String, _ arguments: StatementArguments) throws -> SummaryTable {
                let statement = try db.makeStatement(sql: sql)
                let columns = statement.columnNames
                let rows = try Row.fetchAll(statement, arguments: arguments).map { row in
                    columns.indices.map { SummaryValue(row[$0] as DatabaseValue) }
                }
                return SummaryTable(columns: columns, rows: rows)
            }
            return SummaryExtract(
                dailyMetric: try table(
                    "SELECT * FROM dailyMetric WHERE day >= ? ORDER BY day, deviceId", [fromDay]),
                metricSeries: try table("""
                    SELECT deviceId, day, key, value FROM metricSeries WHERE day >= ?
                    ORDER BY day, deviceId, key
                    """, [fromDay]),
                sleepSession: try table("""
                    SELECT deviceId, startTs, endTs, efficiency, restingHr, avgHrv, stagesJSON,
                           userEdited, startTsAdjusted, stagingSparse
                    FROM sleepSession WHERE endTs >= ? ORDER BY endTs, deviceId
                    """, [fromTs]),
                workout: try table("""
                    SELECT deviceId, startTs, endTs, sport, source, durationS, energyKcal, avgHr, maxHr,
                           strain, distanceM, zonesJSON, steps
                    FROM workout WHERE startTs >= ? ORDER BY startTs, deviceId
                    """, [fromTs]),
                appleDaily: try table(
                    "SELECT * FROM appleDaily WHERE day >= ? ORDER BY day, deviceId", [fromDay]),
                hrMinute: try table("""
                    SELECT deviceId, (ts / 60) * 60 AS ts, ROUND(AVG(bpm), 1) AS bpm
                    FROM hrSample
                    WHERE deviceId IN (SELECT id FROM device UNION SELECT id FROM pairedDevice)
                      AND ts >= ?
                    GROUP BY deviceId, ts / 60
                    ORDER BY deviceId, ts
                    """, [hrFromTs]),
                device: try table(
                    "SELECT id, name, firstSeen, lastSeen FROM device ORDER BY id", []),
                pairedDevice: try table("""
                    SELECT id, brand, model, nickname, sourceKind, status, addedAt, lastSeenAt
                    FROM pairedDevice ORDER BY id
                    """, []))
        }
    }
}
