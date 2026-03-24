import Foundation
import SQLite3

/// SQLite-backed profile database compatible with ai-browser-profile's MemoryDB.
/// Writes to the same schema so Python tools can still read the DB if needed.
public final class ProfileDatabase {
    private var db: OpaquePointer?
    private let dbPath: String

    public init(path: String? = nil) throws {
        let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
        self.dbPath = path ?? "\(homeDir)/ai-browser-profile/memories.db"

        // Ensure parent directory exists
        let dir = (dbPath as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let rc = sqlite3_open(dbPath, &db)
        guard rc == SQLITE_OK else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(db)
            throw AutofillError.sqliteError(msg)
        }

        try execute(Self.schema)
    }

    deinit {
        sqlite3_close(db)
    }

    // MARK: - Schema (compatible with Python MemoryDB)

    private static let schema = """
        CREATE TABLE IF NOT EXISTS memories (
            id INTEGER PRIMARY KEY,
            key TEXT NOT NULL,
            value TEXT NOT NULL,
            confidence REAL DEFAULT 1.0,
            source TEXT,
            appeared_count INTEGER DEFAULT 0,
            accessed_count INTEGER DEFAULT 0,
            created_at TEXT,
            last_appeared_at TEXT,
            last_accessed_at TEXT,
            superseded_by INTEGER REFERENCES memories(id),
            superseded_at TEXT,
            search_text TEXT,
            UNIQUE(key, value)
        );

        CREATE TABLE IF NOT EXISTS memory_tags (
            memory_id INTEGER REFERENCES memories(id) ON DELETE CASCADE,
            tag TEXT NOT NULL,
            PRIMARY KEY (memory_id, tag)
        );
        CREATE INDEX IF NOT EXISTS idx_tags ON memory_tags(tag);

        CREATE TABLE IF NOT EXISTS memory_links (
            source_id INTEGER REFERENCES memories(id) ON DELETE CASCADE,
            target_id INTEGER REFERENCES memories(id) ON DELETE CASCADE,
            relation TEXT NOT NULL,
            created_at TEXT,
            PRIMARY KEY (source_id, target_id, relation)
        );

        CREATE INDEX IF NOT EXISTS idx_search_text ON memories(search_text);

        CREATE TABLE IF NOT EXISTS metadata (
            key TEXT PRIMARY KEY,
            value TEXT
        );
        """

    // MARK: - Upsert

    /// Insert or update a memory entry. Increments appeared_count on conflict.
    public func upsert(_ entry: ProfileEntry) {
        let now = iso8601Now()
        let searchText = "\(entry.key) \(entry.value)".lowercased()

        // Merge source on conflict
        let sql = """
            INSERT INTO memories (key, value, confidence, source, appeared_count, created_at, last_appeared_at, search_text)
            VALUES (?, ?, 1.0, ?, 1, ?, ?, ?)
            ON CONFLICT(key, value) DO UPDATE SET
                appeared_count = appeared_count + 1,
                last_appeared_at = excluded.last_appeared_at,
                source = CASE
                    WHEN source NOT LIKE '%' || excluded.source || '%'
                    THEN source || ', ' || excluded.source
                    ELSE source
                END
            """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }

        bind(stmt, 1, entry.key)
        bind(stmt, 2, entry.value)
        bind(stmt, 3, entry.source)
        bind(stmt, 4, now)
        bind(stmt, 5, now)
        bind(stmt, 6, searchText)
        sqlite3_step(stmt)

        // Insert tags
        let memoryId = sqlite3_last_insert_rowid(db)
        // If it was an update, find the existing id
        let actualId: Int64
        if memoryId == 0 {
            var idStmt: OpaquePointer?
            sqlite3_prepare_v2(db, "SELECT id FROM memories WHERE key=? AND value=?", -1, &idStmt, nil)
            bind(idStmt, 1, entry.key)
            bind(idStmt, 2, entry.value)
            if sqlite3_step(idStmt) == SQLITE_ROW {
                actualId = sqlite3_column_int64(idStmt, 0)
            } else {
                actualId = memoryId
            }
            sqlite3_finalize(idStmt)
        } else {
            actualId = memoryId
        }

        for tag in entry.tags {
            var tagStmt: OpaquePointer?
            sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO memory_tags (memory_id, tag) VALUES (?, ?)", -1, &tagStmt, nil)
            sqlite3_bind_int64(tagStmt, 1, actualId)
            bind(tagStmt, 2, tag)
            sqlite3_step(tagStmt)
            sqlite3_finalize(tagStmt)
        }
    }

    /// Bulk-insert all entries from a BrowserProfile.
    public func ingestProfile(_ profile: BrowserProfile) {
        try? execute("BEGIN TRANSACTION")
        for entry in profile.all {
            upsert(entry)
        }
        try? execute("COMMIT")
    }

    // MARK: - Search

    /// Search by tags, return top N entries.
    public func search(tags: [String], limit: Int = 20) -> [ProfileEntry] {
        let placeholders = tags.map { _ in "?" }.joined(separator: ", ")
        let sql = """
            SELECT m.key, m.value, m.source
            FROM memories m
            JOIN memory_tags t ON m.id = t.memory_id
            WHERE m.superseded_by IS NULL AND t.tag IN (\(placeholders))
            GROUP BY m.id
            ORDER BY m.appeared_count DESC, m.accessed_count DESC
            LIMIT ?
            """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        for (i, tag) in tags.enumerated() {
            bind(stmt, Int32(i + 1), tag)
        }
        sqlite3_bind_int(stmt, Int32(tags.count + 1), Int32(limit))

        var results: [ProfileEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let key = columnText(stmt, 0)
            let value = columnText(stmt, 1)
            let source = columnText(stmt, 2)
            results.append(ProfileEntry(key: key, value: value, tags: tags, source: source))
        }
        return results
    }

    /// Text search across key and value fields.
    public func textSearch(query: String, limit: Int = 15) -> [ProfileEntry] {
        let sql = """
            SELECT m.key, m.value, m.source
            FROM memories m
            WHERE m.superseded_by IS NULL
              AND (m.search_text LIKE ? OR m.key LIKE ? OR m.value LIKE ?)
            ORDER BY m.appeared_count DESC
            LIMIT ?
            """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        let pattern = "%\(query.lowercased())%"
        bind(stmt, 1, pattern)
        bind(stmt, 2, pattern)
        bind(stmt, 3, pattern)
        sqlite3_bind_int(stmt, 4, Int32(limit))

        var results: [ProfileEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let key = columnText(stmt, 0)
            let value = columnText(stmt, 1)
            let source = columnText(stmt, 2)
            results.append(ProfileEntry(key: key, value: value, tags: [], source: source))
        }
        return results
    }

    // MARK: - Delete / Update

    /// Delete entries matching a query (searches key and value).
    public func delete(matching query: String) -> [String] {
        let sql = "SELECT id, key, value FROM memories WHERE lower(value) LIKE ? OR lower(key) LIKE ?"
        let pattern = "%\(query.lowercased())%"

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        bind(stmt, 1, pattern)
        bind(stmt, 2, pattern)

        var deleted: [String] = []
        var idsToDelete: [Int64] = []

        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = sqlite3_column_int64(stmt, 0)
            let key = columnText(stmt, 1)
            let value = columnText(stmt, 2)
            idsToDelete.append(id)
            deleted.append("Deleted: \(key): \(value)")
        }

        for id in idsToDelete {
            try? execute("DELETE FROM memory_tags WHERE memory_id=\(id)")
            try? execute("DELETE FROM memory_links WHERE source_id=\(id) OR target_id=\(id)")
            try? execute("DELETE FROM memories WHERE id=\(id)")
        }

        return deleted
    }

    /// Update entries matching a query with a new value.
    public func update(matching query: String, newValue: String) -> [String] {
        let sql = "SELECT id, key, value FROM memories WHERE lower(value) LIKE ? OR lower(key) LIKE ?"
        let pattern = "%\(query.lowercased())%"

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        bind(stmt, 1, pattern)
        bind(stmt, 2, pattern)

        var updated: [String] = []
        var idsToUpdate: [(id: Int64, key: String, oldValue: String)] = []

        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = sqlite3_column_int64(stmt, 0)
            let key = columnText(stmt, 1)
            let value = columnText(stmt, 2)
            idsToUpdate.append((id, key, value))
        }

        for item in idsToUpdate {
            let searchText = "\(item.key) \(newValue)".lowercased()
            var upStmt: OpaquePointer?
            sqlite3_prepare_v2(db, "UPDATE memories SET value=?, search_text=? WHERE id=?", -1, &upStmt, nil)
            bind(upStmt, 1, newValue)
            bind(upStmt, 2, searchText)
            sqlite3_bind_int64(upStmt, 3, item.id)
            sqlite3_step(upStmt)
            sqlite3_finalize(upStmt)
            updated.append("Updated: \(item.key): \(item.oldValue) -> \(newValue)")
        }

        return updated
    }

    // MARK: - Profile Text

    /// Generate formatted markdown profile text (same output as Python's profile_text()).
    public func profileText() -> String {
        let rows = queryRows("""
            SELECT key, value, appeared_count
            FROM memories
            WHERE superseded_by IS NULL
            ORDER BY appeared_count DESC, accessed_count DESC
            """)

        // Group by key
        var byKey: [String: [(value: String, appeared: Int)]] = [:]
        for row in rows {
            let key = row["key"] ?? ""
            let value = row["value"] ?? ""
            let appeared = Int(row["appeared_count"] ?? "0") ?? 0
            byKey[key, default: []].append((value, appeared))
        }

        // Adaptive thresholds: if max appeared_count is low (fresh DB), lower thresholds
        let maxAppeared = byKey.values.flatMap { $0 }.map(\.appeared).max() ?? 1
        let scale = maxAppeared >= 5 ? 1 : 0  // 0 = fresh DB, use minAppeared=1 everywhere

        func pick(_ k: String, n: Int = 1, minAppeared: Int = 1) -> [String] {
            let threshold = max(1, minAppeared * scale)
            let vals = (byKey[k] ?? []).filter { $0.appeared >= threshold }
            return Array(vals.prefix(n).map(\.value))
        }

        func pickPrefixed(_ prefix: String, n: Int = 20, minAppeared: Int = 1) -> [(suffix: String, value: String)] {
            let threshold = max(1, minAppeared * scale)
            var items: [(String, String, Int)] = []
            for (k, vals) in byKey where k.hasPrefix(prefix) {
                let suffix = String(k.dropFirst(prefix.count))
                if let top = vals.first, top.appeared >= threshold {
                    items.append((suffix, top.value, top.appeared))
                }
            }
            items.sort { $0.2 > $1.2 }
            return items.prefix(n).map { ($0.0, $0.1) }
        }

        var lines = ["## User Profile"]

        // Name
        let firstName = pick("first_name").first
        let lastName = pick("last_name").first
        let fullName = pick("full_name").first ?? [firstName, lastName].compactMap { $0 }.joined(separator: " ")
        if !fullName.isEmpty {
            let gender = pick("gender").first
            let nameLine = gender != nil ? "\(fullName) (\(gender!))" : fullName
            lines.append("**Name:** \(nameLine)")
        }

        // Emails
        let emails = pick("email", n: 10, minAppeared: 5)
        if !emails.isEmpty { lines.append("**Emails:** \(emails.joined(separator: ", "))") }

        // Phones
        let phones = pick("phone", n: 5, minAppeared: 2)
        if !phones.isEmpty { lines.append("**Phones:** \(phones.joined(separator: ", "))") }

        // Handles
        let rawUsernames = pick("username", n: 20, minAppeared: 2)
        let handles = rawUsernames.filter { !$0.contains("@") && !$0.contains(".") }
        if !handles.isEmpty { lines.append("**Handles:** \(handles.joined(separator: ", "))") }

        // Addresses
        let rawStreets = pick("street_address", n: 10, minAppeared: 2)
        var seenStreets = Set<String>()
        var uniqueStreets: [String] = []
        for s in rawStreets {
            let cleaned = s.trimmingCharacters(in: CharacterSet(charactersIn: ", "))
            let normalized = cleaned.lowercased()
                .replacingOccurrences(of: " blvd", with: " boulevard")
                .replacingOccurrences(of: " st.", with: " street")
                .replacingOccurrences(of: " st", with: " street")
            if !seenStreets.contains(normalized) {
                seenStreets.insert(normalized)
                uniqueStreets.append(cleaned)
            }
        }
        for (i, street) in uniqueStreets.enumerated() {
            var parts = [street]
            if i == 0 {
                let cityState = [pick("city").first, pick("state").first].compactMap { $0 }.joined(separator: ", ")
                if !cityState.isEmpty { parts.append(cityState) }
                if let zip = pick("zip").first { parts[parts.count - 1] += " \(zip)" }
                if let country = pick("country").first { parts.append(country) }
            }
            let label = i == 0 ? "**Address:**" : "**Address \(i + 1):**"
            lines.append("\(label) \(parts.joined(separator: ", "))")
        }

        // Payment
        let cardHolder = pick("card_holder_name").first
        let expiries = pick("card_expiry", n: 20)
        let now = Self.currentYearMonth()
        let activeCards = expiries.filter { expiry in
            let parts = expiry.split(separator: "/")
            guard parts.count == 2, let mm = Int(parts[0]), let yyyy = Int(parts[1]) else { return false }
            return String(format: "%04d%02d", yyyy, mm) >= now
        }
        if cardHolder != nil || !activeCards.isEmpty {
            var cardParts: [String] = []
            if let ch = cardHolder { cardParts.append(ch) }
            if !activeCards.isEmpty { cardParts.append("\(activeCards.count) cards on file") }
            lines.append("**Payment:** \(cardParts.joined(separator: ", "))")
        }

        // Companies
        let rawCompanies = pick("company", n: 10, minAppeared: 2)
        var seenCompanies = Set<String>()
        var companies: [String] = []
        for c in rawCompanies {
            let norm = c.lowercased().replacingOccurrences(of: ", inc", with: "").replacingOccurrences(of: " inc", with: "")
            if !seenCompanies.contains(norm) {
                seenCompanies.insert(norm)
                companies.append(c)
            }
        }
        if !companies.isEmpty {
            lines.append("**Companies:** \(companies.joined(separator: ", "))")
        }

        // Tools
        let tools = pickPrefixed("tool:", n: 15)
        if !tools.isEmpty {
            lines.append("**Top Tools:** \(tools.map(\.suffix).joined(separator: ", "))")
        }

        // Accounts grouped by username
        let accounts = pickPrefixed("account:", n: 100)
        var accountsByUser: [String: [String]] = [:]
        for (domain, user) in accounts {
            accountsByUser[user, default: []].append(domain)
        }
        if !accountsByUser.isEmpty {
            lines.append("**Accounts:**")
            let sorted = accountsByUser.sorted { $0.value.count > $1.value.count }.prefix(8)
            for (user, domains) in sorted {
                var seen = Set<String>()
                var shortDomains: [String] = []
                for d in domains {
                    let cleaned = d.replacingOccurrences(of: "www.", with: "")
                    let parts = cleaned.split(separator: ".")
                    var short: String
                    if parts.count >= 2 {
                        short = String(parts[parts.count - 2])
                    } else {
                        short = String(parts[0])
                    }
                    let generic: Set<String> = ["com", "co", "io", "ai", "org", "net", "ru", "gov", "ca", "us"]
                    if generic.contains(short) {
                        short = parts.count > 2 ? String(parts[0]) : cleaned
                    }
                    if short.contains("localhost") { continue }
                    if !seen.contains(short) {
                        seen.insert(short)
                        shortDomains.append(short)
                    }
                }
                let display = shortDomains.prefix(6)
                let extra = shortDomains.count > 6 ? " +\(shortDomains.count - 6)" : ""
                lines.append("  \(user): \(display.joined(separator: ", "))\(extra)")
            }
        }

        // Contacts count
        let contactCount = pickPrefixed("contact:", n: 10000).count
        if contactCount > 0 {
            lines.append("**Contacts:** \(contactCount) total")
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Helpers

    private func execute(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            let msg = err.flatMap { String(cString: $0) } ?? "unknown error"
            sqlite3_free(err)
            throw AutofillError.sqliteError(msg)
        }
    }

    private func bind(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, (value as NSString).utf8String, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    private func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        if let text = sqlite3_column_text(stmt, index) {
            return String(cString: text)
        }
        return ""
    }

    private func queryRows(_ sql: String) -> [[String: String]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        let colCount = sqlite3_column_count(stmt)
        var colNames: [String] = []
        for i in 0..<colCount {
            colNames.append(String(cString: sqlite3_column_name(stmt, i)))
        }

        var rows: [[String: String]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var row: [String: String] = [:]
            for i in 0..<colCount {
                if let text = sqlite3_column_text(stmt, i) {
                    row[colNames[Int(i)]] = String(cString: text)
                }
            }
            rows.append(row)
        }
        return rows
    }

    private func iso8601Now() -> String {
        let f = ISO8601DateFormatter()
        return f.string(from: Date())
    }

    private static func currentYearMonth() -> String {
        let cal = Calendar.current
        let now = Date()
        return String(format: "%04d%02d", cal.component(.year, from: now), cal.component(.month, from: now))
    }
}
