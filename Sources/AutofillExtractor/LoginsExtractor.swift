import Foundation

/// Extracts saved account usernames from Chromium Login Data.
struct LoginsExtractor {

    func extract(browsers: Set<String>?) -> [ProfileEntry] {
        var entries: [ProfileEntry] = []

        for (browserName, basePath) in browserPaths {
            if let filter = browsers, !filter.contains(browserName) { continue }
            if browserName == "safari" || browserName == "firefox" { continue }
            guard FileManager.default.fileExists(atPath: basePath.path) else { continue }

            for profile in findProfiles(in: basePath) {
                let loginData = profile.appendingPathComponent("Login Data")
                entries += extractLoginData(file: loginData, browser: browserName)
            }
        }

        return entries
    }

    // MARK: - Private

    private func extractLoginData(file: URL, browser: String) -> [ProfileEntry] {
        guard let tmp = copyToTemp(file) else { return [] }
        defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }

        var entries: [ProfileEntry] = []
        guard let db = try? SQLiteDatabase(path: tmp.path) else { return entries }

        guard let rows = try? db.queryWithInts(
            "SELECT origin_url, username_value, times_used FROM logins WHERE username_value != '' ORDER BY times_used DESC LIMIT 200"
        ) else { return entries }

        for row in rows {
            guard let url = row["origin_url"] as? String,
                  let username = row["username_value"] as? String else { continue }

            guard let domain = extractDomain(url) else { continue }

            entries.append(ProfileEntry(
                key: "account:\(domain)", value: username,
                tags: ["account"], source: "login:\(domain)"
            ))

            // If it looks like an email, also emit as email
            if username.contains("@") {
                entries.append(ProfileEntry(
                    key: "email", value: username,
                    tags: ["identity", "contact_info", "communication"],
                    source: "login:\(domain)"
                ))
            }
        }

        return entries
    }
}
