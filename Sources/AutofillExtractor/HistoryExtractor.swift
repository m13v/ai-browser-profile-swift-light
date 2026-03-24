import Foundation

/// Extracts top tools/services from browser history.
struct HistoryExtractor {

    func extract(browsers: Set<String>?) -> [ProfileEntry] {
        var domainCounts: [String: Int] = [:]

        // Chromium browsers
        for (browserName, basePath) in browserPaths {
            if let filter = browsers, !filter.contains(browserName) { continue }
            guard FileManager.default.fileExists(atPath: basePath.path) else { continue }

            for profile in findProfiles(in: basePath) {
                let historyFile = profile.appendingPathComponent("History")
                let counts = extractChromiumHistory(historyFile)
                for (domain, count) in counts {
                    domainCounts[domain, default: 0] += count
                }
            }
        }

        // Safari
        if browsers == nil || browsers?.contains("safari") == true {
            let safariHistory = safariPath.appendingPathComponent("History.db")
            let counts = extractSafariHistory(safariHistory)
            for (domain, count) in counts {
                domainCounts[domain, default: 0] += count
            }
        }

        // Firefox
        if browsers == nil || browsers?.contains("firefox") == true {
            for profile in findFirefoxProfiles() {
                let placesFile = profile.appendingPathComponent("places.sqlite")
                let counts = extractFirefoxHistory(placesFile)
                for (domain, count) in counts {
                    domainCounts[domain, default: 0] += count
                }
            }
        }

        // Convert top domains to tool entries
        let sorted = domainCounts.sorted { $0.value > $1.value }.prefix(200)
        var entries: [ProfileEntry] = []
        for (domain, count) in sorted {
            guard let service = serviceNames[domain] else { continue }
            var tags = ["account", "tool"]
            if ["GitHub", "GitLab", "Vercel", "Netlify", "Supabase", "Firebase", "CodeSandbox"].contains(service) {
                tags += ["work", "dev"]
            } else if ["Gmail", "Slack", "WhatsApp", "Discord", "Microsoft Teams", "Missive", "OpenPhone"].contains(service) {
                tags.append("communication")
            } else if ["LinkedIn", "X/Twitter", "Instagram", "Facebook", "Reddit", "YouTube", "Product Hunt"].contains(service) {
                tags.append("social")
            } else if ["Stripe", "QuickBooks", "Coinbase", "Gusto", "Polymarket"].contains(service) {
                tags.append("finance")
            } else if ["ChatGPT", "Claude", "Anthropic Console"].contains(service) {
                tags.append("ai")
            }
            entries.append(ProfileEntry(key: "tool:\(service)", value: String(count), tags: tags, source: "history:\(domain)"))
        }
        return entries
    }

    // MARK: - Private

    private func extractChromiumHistory(_ file: URL) -> [String: Int] {
        guard let tmp = copyToTemp(file) else { return [:] }
        defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }

        var counts: [String: Int] = [:]
        guard let db = try? SQLiteDatabase(path: tmp.path) else { return counts }

        if let rows = try? db.queryWithInts(
            "SELECT url, visit_count FROM urls ORDER BY last_visit_time DESC LIMIT 10000"
        ) {
            for row in rows {
                if let url = row["url"] as? String, let visitCount = row["visit_count"] as? Int,
                   let domain = extractDomain(url) {
                    counts[domain, default: 0] += max(visitCount, 1)
                }
            }
        }
        return counts
    }

    private func extractSafariHistory(_ file: URL) -> [String: Int] {
        guard let tmp = copyToTemp(file) else { return [:] }
        defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }

        var counts: [String: Int] = [:]
        guard let db = try? SQLiteDatabase(path: tmp.path) else { return counts }

        if let rows = try? db.queryWithInts(
            "SELECT url, visit_count FROM history_items ORDER BY visit_count DESC LIMIT 10000"
        ) {
            for row in rows {
                if let url = row["url"] as? String, let visitCount = row["visit_count"] as? Int,
                   let domain = extractDomain(url) {
                    counts[domain, default: 0] += max(visitCount, 1)
                }
            }
        }
        return counts
    }

    private func extractFirefoxHistory(_ file: URL) -> [String: Int] {
        guard let tmp = copyToTemp(file) else { return [:] }
        defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }

        var counts: [String: Int] = [:]
        guard let db = try? SQLiteDatabase(path: tmp.path) else { return counts }

        if let rows = try? db.queryWithInts(
            "SELECT url, visit_count FROM moz_places WHERE visit_count > 0 ORDER BY visit_count DESC LIMIT 10000"
        ) {
            for row in rows {
                if let url = row["url"] as? String, let visitCount = row["visit_count"] as? Int,
                   let domain = extractDomain(url) {
                    counts[domain, default: 0] += max(visitCount, 1)
                }
            }
        }
        return counts
    }
}
