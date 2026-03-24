import Foundation

/// Extracts autofill data from Chromium-based browsers on macOS.
/// Zero external dependencies — uses only system SQLite and Foundation.
public struct AutofillExtractor: Sendable {

    public init() {}

    /// Extract autofill data from all detected Chromium browsers.
    /// - Parameter browsers: Optional filter — e.g. ["arc", "chrome"]. Nil = all.
    /// - Returns: Combined extraction result.
    public func extractAll(browsers: Set<String>? = nil) -> AutofillResult {
        var result = AutofillResult()

        for (browserName, basePath) in browserPaths {
            if let filter = browsers, !filter.contains(browserName) {
                continue
            }
            guard FileManager.default.fileExists(atPath: basePath.path) else { continue }

            let profiles = findProfiles(in: basePath)
            for profile in profiles {
                let webData = profile.appendingPathComponent("Web Data")
                guard FileManager.default.fileExists(atPath: webData.path) else { continue }

                if let extracted = extractWebData(
                    browser: browserName,
                    profileName: profile.lastPathComponent,
                    webDataPath: webData
                ) {
                    result.addresses += extracted.addresses
                    result.formFields += extracted.formFields
                    result.cards += extracted.cards
                }
            }
        }

        return result
    }

    /// Extract from a specific Web Data file.
    public func extractWebData(browser: String, profileName: String, webDataPath: URL) -> AutofillResult? {
        guard let tmpDB = copyToTemp(webDataPath) else { return nil }
        defer { try? FileManager.default.removeItem(at: tmpDB.deletingLastPathComponent()) }

        var result = AutofillResult()
        let sourcePrefix = "autofill:\(browser):\(profileName)"

        guard let db = try? SQLiteDatabase(path: tmpDB.path) else { return nil }

        // 1. Structured address profiles
        extractAddresses(db: db, source: sourcePrefix, into: &result)

        // 2. Form autofill entries
        extractFormFields(db: db, browser: browser, profileName: profileName, into: &result)

        // 3. Credit card metadata (no card numbers)
        extractCards(db: db, browser: browser, profileName: profileName, into: &result)

        return result
    }

    // MARK: - Private

    private func findProfiles(in basePath: URL) -> [URL] {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: basePath, includingPropertiesForKeys: nil
        ) else { return [] }

        return contents
            .filter { $0.hasDirectoryPath }
            .filter { $0.lastPathComponent == "Default" || $0.lastPathComponent.hasPrefix("Profile ") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func copyToTemp(_ src: URL) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: src.path) else { return nil }

        let tmpDir = fm.temporaryDirectory.appendingPathComponent("autofill_\(UUID().uuidString)")
        do {
            try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            let dst = tmpDir.appendingPathComponent(src.lastPathComponent)
            try fm.copyItem(at: src, to: dst)

            // Copy WAL/SHM files if they exist
            for suffix in ["-wal", "-shm"] {
                let walSrc = src.deletingLastPathComponent()
                    .appendingPathComponent(src.lastPathComponent + suffix)
                if fm.fileExists(atPath: walSrc.path) {
                    let walDst = tmpDir.appendingPathComponent(src.lastPathComponent + suffix)
                    try fm.copyItem(at: walSrc, to: walDst)
                }
            }

            return dst
        } catch {
            try? fm.removeItem(at: tmpDir)
            return nil
        }
    }

    private func extractAddresses(db: SQLiteDatabase, source: String, into result: inout AutofillResult) {
        // Get use counts per guid
        var useCounts: [String: Int] = [:]
        if let rows = try? db.queryWithInts("SELECT guid, use_count FROM addresses") {
            for row in rows {
                if let guid = row["guid"] as? String, let count = row["use_count"] as? Int {
                    useCounts[guid] = count
                }
            }
        }

        // Extract address type tokens
        guard let rows = try? db.query(
            "SELECT guid, type, value FROM address_type_tokens WHERE value != ''"
        ) else { return }

        for row in rows {
            guard let typeStr = row["type"], let typeCode = Int(typeStr),
                  let value = row["value"] else { continue }

            let key: String
            let tags: [String]

            if let mapped = addressTypeMap[typeCode] {
                key = mapped.key
                tags = mapped.tags
            } else {
                key = "address_type_\(typeCode)"
                tags = ["address"]
            }

            result.addresses.append(AutofillEntry(key: key, value: value, tags: tags, source: source))
        }
    }

    private func extractFormFields(db: SQLiteDatabase, browser: String, profileName: String, into result: inout AutofillResult) {
        guard let rows = try? db.queryWithInts(
            "SELECT name, value, count FROM autofill WHERE value != '' ORDER BY count DESC"
        ) else { return }

        for row in rows {
            guard let rawField = row["name"] as? String,
                  let value = row["value"] as? String,
                  let useCount = row["count"] as? Int else { continue }

            // Skip noise
            if isNoiseField(rawField) { continue }
            if useCount < 2 { continue }
            if value.count > 500 { continue }

            let cleaned = cleanFieldName(rawField)
            if cleaned.isEmpty || cleaned.count < 2 { continue }

            let key: String
            let tags: [String]

            if let mapped = autofillFieldMap[cleaned] {
                key = mapped.key
                tags = mapped.tags
            } else {
                key = "autofill:\(cleaned)"
                tags = inferTags(cleaned)
            }

            result.formFields.append(AutofillEntry(
                key: key, value: value, tags: tags,
                source: "form:\(browser):\(profileName)"
            ))
        }
    }

    private func extractCards(db: SQLiteDatabase, browser: String, profileName: String, into result: inout AutofillResult) {
        guard let rows = try? db.query(
            "SELECT name_on_card, expiration_month, expiration_year, nickname FROM credit_cards"
        ) else { return }

        let source = "card:\(browser):\(profileName)"

        for row in rows {
            if let name = row["name_on_card"], !name.isEmpty {
                result.cards.append(AutofillEntry(
                    key: "card_holder_name", value: name,
                    tags: ["payment", "identity"], source: source
                ))
            }
            if let month = row["expiration_month"], let year = row["expiration_year"],
               !month.isEmpty, !year.isEmpty {
                let expiry = String(format: "%02d/%@", Int(month) ?? 0, year)
                result.cards.append(AutofillEntry(
                    key: "card_expiry", value: expiry,
                    tags: ["payment"], source: source
                ))
            }
            if let nickname = row["nickname"], !nickname.isEmpty {
                result.cards.append(AutofillEntry(
                    key: "card_nickname", value: nickname,
                    tags: ["payment"], source: source
                ))
            }
        }
    }
}
