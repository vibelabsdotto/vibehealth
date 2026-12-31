import Foundation
import GRDB

/// Everything on this iPhone. The server only ever gets a copy.
nonisolated final class Store: Sendable {
    let database: DatabasePool
    /// Per-second samples are only needed to analyse a night. Minutes stay forever.
    static let sampleLifetime = 45 * 86400

    init(path: String) throws {
        var configuration = Configuration()
        // Background sync must work while the phone is locked.
        configuration.prepareDatabase { try $0.execute(sql: "PRAGMA synchronous = FULL") }
        database = try DatabasePool(path: path, configuration: configuration)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: path)
        try Self.migrator.migrate(database)
    }

    static func onDisk(named name: String = "vibehealth") throws -> Store {
        let folder = URL.applicationSupportDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try Store(path: folder.appending(path: "\(name).sqlite").path)
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("1") { db in
            try db.execute(sql: """
                CREATE TABLE sample (
                  time INTEGER PRIMARY KEY, rate INTEGER, rr BLOB,
                  x REAL, y REAL, z REAL, worn INTEGER NOT NULL, temperature INTEGER
                );
                CREATE TABLE minute (
                  time INTEGER PRIMARY KEY, rate REAL NOT NULL, low INTEGER NOT NULL, high INTEGER NOT NULL,
                  motion REAL NOT NULL, sent INTEGER NOT NULL DEFAULT 0
                );
                CREATE TABLE day (key TEXT PRIMARY KEY, body BLOB NOT NULL, sent INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE mood (
                  id TEXT PRIMARY KEY, time REAL NOT NULL, lightness REAL NOT NULL, tension REAL NOT NULL,
                  note TEXT NOT NULL, deleted INTEGER NOT NULL, updated REAL NOT NULL, sent INTEGER NOT NULL DEFAULT 0
                );
                CREATE INDEX mood_time ON mood (time);
                CREATE TABLE unknown_frame (id INTEGER PRIMARY KEY, received REAL NOT NULL, bytes BLOB NOT NULL);
                """)
        }
        migrator.registerMigration("2") { db in
            try db.execute(sql: "ALTER TABLE sample ADD COLUMN red INTEGER; ALTER TABLE sample ADD COLUMN infrared INTEGER;")
        }
        migrator.registerMigration("3") { db in
            try db.execute(sql: "ALTER TABLE mood ADD COLUMN gratitude TEXT;")
        }
        migrator.registerMigration("4") { db in
            // Temperatures so far came from a field that holds something else.
            try db.execute(sql: """
                ALTER TABLE sample ADD COLUMN steps INTEGER; ALTER TABLE minute ADD COLUMN steps INTEGER;
                UPDATE sample SET temperature = NULL;
                """)
        }
        migrator.registerMigration("5") { db in
            try db.execute(sql: "ALTER TABLE sample ADD COLUMN oxygen INTEGER;")
        }
        migrator.registerMigration("6") { db in
            // Seconds at rest counted as not worn, because that was read from a field that holds something else.
            try db.execute(sql: "UPDATE sample SET worn = 1 WHERE rate IS NOT NULL AND worn = 0;")
        }
        migrator.registerMigration("7") { db in
            // Turning the wrist once was enough to look like exercise. Steps say it better.
            try db.execute(sql: "ALTER TABLE minute DROP COLUMN motion;")
        }
        return migrator
    }

    // MARK: Strap data

    func save(samples: [Sample], unknown: [Frame]) async throws {
        try await database.write { db in
            let statement = try db.makeStatement(sql: """
                INSERT INTO sample (time, rate, rr, x, y, z, worn, temperature, red, infrared, steps, oxygen) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (time) DO UPDATE SET
                  rate = COALESCE(excluded.rate, rate),
                  rr = CASE WHEN length(excluded.rr) > 0 THEN excluded.rr ELSE rr END,
                  x = excluded.x, y = excluded.y, z = excluded.z, worn = excluded.worn, temperature = excluded.temperature,
                  red = excluded.red, infrared = excluded.infrared, steps = excluded.steps, oxygen = excluded.oxygen
                """)
            for sample in samples { try statement.execute(arguments: sample.arguments) }
            for frame in unknown {
                try db.execute(sql: "INSERT INTO unknown_frame (received, bytes) VALUES (?, ?)",
                               arguments: [Date.now.timeIntervalSince1970, Data(frame.bytes)])
            }
            if let first = samples.map(\.time).min(), let last = samples.map(\.time).max() {
                try Self.summarize(db, from: first, through: last)
            }
        }
    }

    /// Live values never overwrite what the strap stored itself.
    func save(live samples: [Sample]) async throws {
        try await database.write { db in
            let statement = try db.makeStatement(sql: """
                INSERT INTO sample (time, rate, rr, x, y, z, worn, temperature, red, infrared, steps, oxygen) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (time) DO UPDATE SET rate = COALESCE(rate, excluded.rate),
                  rr = CASE WHEN length(rr) > 0 THEN rr ELSE excluded.rr END
                """)
            for sample in samples { try statement.execute(arguments: sample.arguments) }
            if let first = samples.first, let last = samples.last { try Self.summarize(db, from: first.time, through: last.time) }
        }
    }

    private static func summarize(_ db: Database, from first: Int, through last: Int) throws {
        try db.execute(sql: """
            INSERT INTO minute (time, rate, low, high, steps)
            SELECT time / 60 * 60, AVG(rate), MIN(rate), MAX(rate), MAX(steps)
            FROM sample WHERE time >= ? AND time < ? AND rate IS NOT NULL AND worn = 1 GROUP BY time / 60
            ON CONFLICT (time) DO UPDATE SET rate = excluded.rate, low = excluded.low, high = excluded.high,
              steps = COALESCE(excluded.steps, steps), sent = 0
            """, arguments: [first / 60 * 60, last / 60 * 60 + 60])
    }

    func samples(in range: Range<Int>) async throws -> [Sample] {
        try await database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM sample WHERE time >= ? AND time < ? ORDER BY time",
                             arguments: [range.lowerBound, range.upperBound]).map(Sample.init(row:))
        }
    }

    func minutes(in range: Range<Int>) async throws -> [Minute] {
        try await database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM minute WHERE time >= ? AND time < ? ORDER BY time",
                             arguments: [range.lowerBound, range.upperBound]).map {
                Minute(time: $0["time"], rate: $0["rate"], low: $0["low"], high: $0["high"], steps: $0["steps"])
            }
        }
    }

    func save(minutes: [Minute], sent: Bool) async throws {
        try await database.write { db in
            let statement = try db.makeStatement(sql: """
                INSERT INTO minute (time, rate, low, high, sent) VALUES (?, ?, ?, ?, ?) ON CONFLICT (time) DO NOTHING
                """)
            for minute in minutes {
                try statement.execute(arguments: [minute.time, minute.rate, minute.low, minute.high, sent])
            }
        }
    }

    /// Steps the strap has counted in this time. The counter runs on through gaps, and a step down means it began anew.
    func steps(in range: Range<Int>) async throws -> Int? {
        try await database.read { db in
            try Int.fetchOne(db, sql: """
                SELECT SUM(MAX(steps - before, 0)) FROM (
                  SELECT time, steps, LAG(steps) OVER (ORDER BY time) AS before FROM minute
                  WHERE time >= ? AND time < ? AND steps IS NOT NULL
                ) WHERE time >= ? AND before IS NOT NULL
                """, arguments: [range.lowerBound - 86400, range.upperBound, range.lowerBound])
        }
    }

    func newestSample() async throws -> Date? {
        try await database.read { db in
            try Double.fetchOne(db, sql: "SELECT MAX(time) FROM sample").map(Date.init(timeIntervalSince1970:))
        }
    }

    func dropExpiredSamples(now: Date = .now) async throws {
        try await database.write { db in
            try db.execute(sql: "DELETE FROM sample WHERE time < ?", arguments: [Int(now.timeIntervalSince1970) - Self.sampleLifetime])
        }
    }

    // MARK: Days

    func days() async throws -> [Day] {
        try await database.read { db in
            try Data.fetchAll(db, sql: "SELECT body FROM day ORDER BY key").compactMap { try? Coding.decoder.decode(Day.self, from: $0) }
        }
    }

    func save(days: [Day], sent: Bool = false) async throws {
        try await database.write { db in
            for day in days {
                try db.execute(sql: """
                    INSERT INTO day (key, body, sent) VALUES (?, ?, ?)
                    ON CONFLICT (key) DO UPDATE SET body = excluded.body, sent = excluded.sent WHERE body <> excluded.body
                    """, arguments: [day.key.description, try Coding.encoder.encode(day), sent])
            }
        }
    }

    /// Days from the server fill holes. What this iPhone measured itself stays, unless it is only a piece of a day the WHOOP account knows in full.
    func merge(days: [Day]) async throws {
        try await database.write { db in
            for day in days {
                let local = try Data.fetchOne(db, sql: "SELECT body FROM day WHERE key = ?", arguments: [day.key.description])
                    .flatMap { try? Coding.decoder.decode(Day.self, from: $0) }
                if let local, !local.isEmpty, local.origin == .strap, day.origin == .strap || local.sleepEdit != nil || local.night?.outweighs(day.night) == true { continue }
                try db.execute(sql: "INSERT OR REPLACE INTO day (key, body, sent) VALUES (?, ?, 1)",
                               arguments: [day.key.description, try Coding.encoder.encode(day)])
            }
        }
    }

    // MARK: Mood

    func moods() async throws -> [Mood] {
        try await database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM mood WHERE deleted = 0 ORDER BY time").map(Mood.init(row:))
        }
    }

    /// Newest change wins, no matter where it was made.
    func save(moods: [Mood], sent: Bool = false) async throws {
        try await database.write { db in
            for mood in moods {
                try db.execute(sql: """
                    INSERT INTO mood (id, time, lightness, tension, note, gratitude, deleted, updated, sent) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (id) DO UPDATE SET time = excluded.time, lightness = excluded.lightness, tension = excluded.tension,
                      note = excluded.note, gratitude = excluded.gratitude, deleted = excluded.deleted, updated = excluded.updated, sent = excluded.sent
                    WHERE excluded.updated >= updated
                    """, arguments: [mood.id.uuidString, mood.date.timeIntervalSince1970, mood.lightness, mood.tension,
                                     mood.note, String(decoding: try Coding.encoder.encode(mood.gratitude), as: UTF8.self), mood.deleted, mood.updated.timeIntervalSince1970, sent])
            }
        }
    }

    // MARK: Outbox

    struct Outbox: Sendable {
        var days: [Day]
        var minutes: [Minute]
        var moods: [Mood]
        var isEmpty: Bool { days.isEmpty && minutes.isEmpty && moods.isEmpty }
    }

    func outbox(minuteLimit: Int = 5000, dayLimit: Int = 60) async throws -> Outbox {
        try await database.read { db in
            Outbox(
                days: try Data.fetchAll(db, sql: "SELECT body FROM day WHERE sent = 0 ORDER BY key LIMIT ?", arguments: [dayLimit])
                    .compactMap { try? Coding.decoder.decode(Day.self, from: $0) },
                minutes: try Row.fetchAll(db, sql: "SELECT * FROM minute WHERE sent = 0 ORDER BY time LIMIT ?", arguments: [minuteLimit])
                    .map { Minute(time: $0["time"], rate: $0["rate"], low: $0["low"], high: $0["high"]) },
                moods: try Row.fetchAll(db, sql: "SELECT * FROM mood WHERE sent = 0 LIMIT 500").map(Mood.init(row:)))
        }
    }

    /// Marks exactly what was sent. Rows that changed in the meantime go out again.
    func markSent(_ outbox: Outbox) async throws {
        try await database.write { db in
            for day in outbox.days {
                try db.execute(sql: "UPDATE day SET sent = 1 WHERE key = ? AND body = ?",
                               arguments: [day.key.description, try Coding.encoder.encode(day)])
            }
            let statement = try db.makeStatement(sql: "UPDATE minute SET sent = 1 WHERE time = ? AND rate = ?")
            for minute in outbox.minutes { try statement.execute(arguments: [minute.time, minute.rate]) }
            for mood in outbox.moods {
                try db.execute(sql: "UPDATE mood SET sent = 1 WHERE id = ? AND updated = ?",
                               arguments: [mood.id.uuidString, mood.updated.timeIntervalSince1970])
            }
        }
    }

    func markEverythingUnsent() async throws {
        try await database.write { db in
            for table in ["day", "minute", "mood"] { try db.execute(sql: "UPDATE \(table) SET sent = 0") }
        }
    }

    func erase() async throws {
        try await database.write { db in
            for table in ["sample", "minute", "day", "mood", "unknown_frame"] { try db.execute(sql: "DELETE FROM \(table)") }
        }
        try await database.vacuum()
    }
}

nonisolated extension Sample {
    fileprivate var arguments: StatementArguments {
        let intervals = Data(rr.flatMap { UInt16(clamping: $0).littleEndianBytes })
        return [time, heartRate, intervals, gravity?.x, gravity?.y, gravity?.z, worn, skinTemperatureRaw, redRaw, infraredRaw, stepCounter, oxygen]
    }

    fileprivate init(row: Row) {
        let bytes = [UInt8](row["rr"] as Data? ?? Data())
        var gravity: SIMD3<Float>?
        if let x = row["x"] as Double?, let y = row["y"] as Double?, let z = row["z"] as Double? {
            gravity = SIMD3(Float(x), Float(y), Float(z))
        }
        self.init(time: row["time"], heartRate: row["rate"],
                  rr: stride(from: 0, to: bytes.count - 1, by: 2).map { Int(bytes[$0]) | Int(bytes[$0 + 1]) << 8 },
                  gravity: gravity, worn: row["worn"], skinTemperatureRaw: row["temperature"], stepCounter: row["steps"], oxygen: row["oxygen"], redRaw: row["red"], infraredRaw: row["infrared"])
    }
}

nonisolated extension Mood {
    fileprivate init(row: Row) {
        self.init(id: UUID(uuidString: row["id"]) ?? UUID(), date: Date(timeIntervalSince1970: row["time"]),
                  lightness: row["lightness"], tension: row["tension"], note: row["note"],
                  gratitude: (row["gratitude"] as String?).flatMap { try? Coding.decoder.decode([String].self, from: Data($0.utf8)) } ?? [], deleted: row["deleted"],
                  updated: Date(timeIntervalSince1970: row["updated"]))
    }
}
