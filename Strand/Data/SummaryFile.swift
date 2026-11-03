import Foundation
import WhoopStore

/// A small JSON file, `noop-summary.json`, kept in the Backup & Sync folder for the user's own scripts to
/// read (format: docs/SUMMARY_FILE.md).
///
/// A backup holds the whole database, 35 MB and growing, and a cloud folder can take a long time to carry
/// a file that size off the phone. A script that only wants recent figures needs a few hundred KB: the
/// last 35 days of daily figures, sleep sessions and workouts, and 8 days of heart rate per minute. This
/// file holds just that, so it reaches the user's other devices quickly.
///
/// Opt-in (default OFF) and only written when a backup folder is chosen. It is the same data the backups
/// already put in that folder, so it adds no new destination. Written after a completed strap sync, after
/// a deferred re-score finishes, and when the app goes to the background. At most once every 15 minutes,
/// and not at all when nothing in it has changed, because a strap syncs every few minutes and each
/// rewrite costs a cloud upload.
///
/// Apple platforms only for now. Android has no Backup & Sync folder export of this kind yet; a twin would
/// add the same file to its folder backup.
enum SummaryFile {

    static let enabledKey = "noop.summaryFile.enabled"
    static let lastWrittenMsKey = "noop.summaryFile.lastWrittenMs"
    /// When the last build ran, written or not. Persisted, so relaunches cannot bypass the interval.
    static let lastBuiltMsKey = "noop.summaryFile.lastBuiltMs"
    static let lastContentHashKey = "noop.summaryFile.lastContentHash"

    static let fileName = "noop-summary.json"
    static let formatVersion = 1
    /// Days of daily figures, sleep and workouts, counting today.
    static let windowDays = 35
    /// Days of per-minute heart rate, counting today. Covers a Monday-to-Sunday week.
    static let heartRateDays = 8
    /// Shortest gap between two builds unless forced.
    static let minIntervalMs = 15 * 60 * 1000

    enum Outcome: Equatable {
        case off
        case noFolder
        case notDue
        case unchanged
        case written(bytes: Int)
        case failed(String)
    }

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var lastWrittenMs: Int { UserDefaults.standard.integer(forKey: lastWrittenMsKey) }

    // MARK: - Entry point

    /// Build and write the file if the user turned it on, a folder is chosen, and it is due. `force`
    /// skips the 15-minute interval, for the moment the user turns the file on.
    @MainActor
    @discardableResult
    static func writeIfDue(repo: Repository, force: Bool = false,
                           defaults: UserDefaults = .standard) async -> Outcome {
        guard defaults.bool(forKey: enabledKey) else { return .off }
        guard FolderBackup.hasFolder else { return .noFolder }
        let now = Date()
        let nowMs = Int(now.timeIntervalSince1970 * 1000)
        guard force || isDue(nowMs: nowMs, lastBuiltMs: defaults.integer(forKey: lastBuiltMsKey)) else {
            return .notDue
        }
        defaults.set(nowMs, forKey: lastBuiltMsKey)
        guard let store = await repo.storeHandle() else { return .failed("Couldn't open the local store.") }

        let zone = TimeZone.current
        let window = Self.window(now: now, timeZone: zone)
        let profile = Profile(age: positive(defaults.integer(forKey: "profile.age")),
                              weightKg: positive(defaults.double(forKey: "profile.weightKg")))
        let info = Bundle.main.infoDictionary
        let app = AppInfo(version: info?["CFBundleShortVersionString"] as? String ?? "?",
                          build: info?["CFBundleVersion"] as? String ?? "?")
        let previousHash = defaults.string(forKey: lastContentHashKey)

        let result: Result<(Data, String)?, Error> = await Task.detached(priority: .utility) {
            do {
                let extract = try await store.summaryExtract(fromDay: window.fromDay, fromTs: window.fromTs,
                                                             hrFromTs: window.hrFromTs)
                let encoded = try encode(extract: extract, window: window, profile: profile, app: app,
                                         timeZone: zone, generatedAt: now)
                guard encoded.contentHash != previousHash else { return .success(nil) }
                guard FolderBackup.writeFile(named: fileName, data: encoded.file) else {
                    return .failure(WriteError())
                }
                return .success((encoded.file, encoded.contentHash))
            } catch {
                return .failure(error)
            }
        }.value

        switch result {
        case .success(nil):
            return .unchanged
        case .success(let (file, hash)?):
            defaults.set(hash, forKey: lastContentHashKey)
            defaults.set(nowMs, forKey: lastWrittenMsKey)
            return .written(bytes: file.count)
        case .failure(let error as WriteError):
            return .failed(error.message)
        case .failure(let error):
            return .failed("Couldn't read the summary data: \(error.localizedDescription)")
        }
    }

    private struct WriteError: Error {
        let message = "Couldn't write the summary file to the backup folder."
    }

    // MARK: - Pure logic

    /// Whether a non-forced build may run: the last one was at least `minIntervalMs` ago, or the clock
    /// moved backwards past it.
    static func isDue(nowMs: Int, lastBuiltMs: Int) -> Bool {
        lastBuiltMs <= 0 || nowMs - lastBuiltMs >= minIntervalMs || nowMs < lastBuiltMs
    }

    struct Window: Equatable {
        /// First local day of daily figures, yyyy-MM-dd.
        let fromDay: String
        let toDay: String
        /// Start of `fromDay`, unix seconds. Sleep sessions ending and workouts starting from here.
        let fromTs: Int
        /// Start of the first local day of heart rate, unix seconds.
        let hrFromTs: Int
    }

    /// The days the file covers, in local days of `timeZone`, ending today.
    static func window(now: Date, timeZone: TimeZone) -> Window {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let today = cal.startOfDay(for: now)
        let from = cal.date(byAdding: .day, value: -(windowDays - 1), to: today) ?? today
        let hrFrom = cal.date(byAdding: .day, value: -(heartRateDays - 1), to: today) ?? today
        let fmt = DateFormatter()
        fmt.calendar = cal
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = timeZone
        fmt.dateFormat = "yyyy-MM-dd"
        return Window(fromDay: fmt.string(from: from), toDay: fmt.string(from: today),
                      fromTs: Int(from.timeIntervalSince1970), hrFromTs: Int(hrFrom.timeIntervalSince1970))
    }

    struct Profile: Equatable, Encodable {
        let age: Int?
        let weightKg: Double?
    }

    struct AppInfo: Equatable, Encodable {
        let version: String
        let build: String
    }

    private struct Body: Encodable {
        let format = "noop-summary"
        let version: Int
        /// Left out of the content hash, so a file is only rewritten when the data in it changed.
        var generatedAt: String?
        let timeZone: String
        let fromDay: String
        let toDay: String
        let heartRateFromTs: Int
        let profile: Profile
        let app: AppInfo
        let tables: [String: SummaryTable]
    }

    /// The file's bytes, and a hash of everything in it except `generatedAt`. Keys are sorted, so the
    /// same data always encodes to the same bytes.
    static func encode(extract: SummaryExtract, window: Window, profile: Profile, app: AppInfo,
                       timeZone: TimeZone, generatedAt: Date) throws -> (file: Data, contentHash: String) {
        var body = Body(version: formatVersion, generatedAt: nil, timeZone: timeZone.identifier,
                        fromDay: window.fromDay, toDay: window.toDay, heartRateFromTs: window.hrFromTs,
                        profile: profile, app: app,
                        tables: Dictionary(uniqueKeysWithValues: extract.namedTables))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let hash = fnv1a64Hex(try encoder.encode(body))
        let stamp = ISO8601DateFormatter()
        stamp.timeZone = timeZone
        stamp.formatOptions = [.withInternetDateTime]
        body.generatedAt = stamp.string(from: generatedAt)
        return (try encoder.encode(body), hash)
    }

    /// FNV-1a, 64-bit, as 16 hex digits. Only compared with the previous value on the same device.
    static func fnv1a64Hex(_ data: Data) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            h ^= UInt64(byte)
            h = h &* 0x0000_0100_0000_01b3
        }
        return String(format: "%016llx", h)
    }

    private static func positive(_ v: Int) -> Int? { v > 0 ? v : nil }
    private static func positive(_ v: Double) -> Double? { v > 0 ? v : nil }
}
