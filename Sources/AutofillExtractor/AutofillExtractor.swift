import Foundation

/// Extracts user profile data from Chromium-based browsers on macOS.
/// Zero external dependencies — uses only system SQLite and Foundation.
///
/// Sources: autofill (Web Data), history, logins, bookmarks.
/// Supports: Arc, Chrome, Brave, Edge, Safari, Firefox.
public struct AutofillExtractor: Sendable {

    public init() {}

    /// Extract profile data from all detected browsers.
    /// - Parameter browsers: Optional filter — e.g. ["arc", "chrome"]. Nil = all.
    /// - Returns: Combined browser profile.
    public func extractAll(browsers: Set<String>? = nil) -> BrowserProfile {
        var result = BrowserProfile()

        // 1. Autofill — addresses, form fields, credit cards
        for (browserName, basePath) in browserPaths {
            if let filter = browsers, !filter.contains(browserName) { continue }
            guard FileManager.default.fileExists(atPath: basePath.path) else { continue }

            for profile in findProfiles(in: basePath) {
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

        // 2. History — top tools/services
        result.tools = HistoryExtractor().extract(browsers: browsers)

        // 3. Logins — saved accounts and emails
        result.accounts = LoginsExtractor().extract(browsers: browsers)

        // 4. Bookmarks — bookmarked services and domains
        result.bookmarks = BookmarksExtractor().extract(browsers: browsers)

        return result
    }

    /// Extract autofill data from a specific Web Data file.
    public func extractWebData(browser: String, profileName: String, webDataPath: URL) -> BrowserProfile? {
        guard let tmpDB = copyToTemp(webDataPath) else { return nil }
        defer { try? FileManager.default.removeItem(at: tmpDB.deletingLastPathComponent()) }

        var result = BrowserProfile()
        let sourcePrefix = "autofill:\(browser):\(profileName)"

        guard let db = try? SQLiteDatabase(path: tmpDB.path) else { return nil }

        extractAddresses(db: db, source: sourcePrefix, into: &result)
        extractFormFields(db: db, browser: browser, profileName: profileName, into: &result)
        extractCards(db: db, browser: browser, profileName: profileName, into: &result)

        return result
    }

    // MARK: - Private (Autofill)

    private func extractAddresses(db: SQLiteDatabase, source: String, into result: inout BrowserProfile) {
        var useCounts: [String: Int] = [:]
        if let rows = try? db.queryWithInts("SELECT guid, use_count FROM addresses") {
            for row in rows {
                if let guid = row["guid"] as? String, let count = row["use_count"] as? Int {
                    useCounts[guid] = count
                }
            }
        }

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

            result.addresses.append(ProfileEntry(key: key, value: value, tags: tags, source: source))
        }
    }

    private func extractFormFields(db: SQLiteDatabase, browser: String, profileName: String, into result: inout BrowserProfile) {
        guard let rows = try? db.queryWithInts(
            "SELECT name, value, count FROM autofill WHERE value != '' ORDER BY count DESC"
        ) else { return }

        for row in rows {
            guard let rawField = row["name"] as? String,
                  let value = row["value"] as? String,
                  let useCount = row["count"] as? Int else { continue }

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

            result.formFields.append(ProfileEntry(
                key: key, value: value, tags: tags,
                source: "form:\(browser):\(profileName)"
            ))
        }
    }

    private func extractCards(db: SQLiteDatabase, browser: String, profileName: String, into result: inout BrowserProfile) {
        guard let rows = try? db.query(
            "SELECT name_on_card, expiration_month, expiration_year, nickname FROM credit_cards"
        ) else { return }

        let source = "card:\(browser):\(profileName)"

        for row in rows {
            if let name = row["name_on_card"], !name.isEmpty {
                result.cards.append(ProfileEntry(
                    key: "card_holder_name", value: name,
                    tags: ["payment", "identity"], source: source
                ))
            }
            if let month = row["expiration_month"], let year = row["expiration_year"],
               !month.isEmpty, !year.isEmpty {
                let expiry = String(format: "%02d/%@", Int(month) ?? 0, year)
                result.cards.append(ProfileEntry(
                    key: "card_expiry", value: expiry,
                    tags: ["payment"], source: source
                ))
            }
            if let nickname = row["nickname"], !nickname.isEmpty {
                result.cards.append(ProfileEntry(
                    key: "card_nickname", value: nickname,
                    tags: ["payment"], source: source
                ))
            }
        }
    }
}
