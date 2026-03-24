import Foundation

/// Extracts bookmarks from Chromium, Safari, and Firefox.
struct BookmarksExtractor {

    private static let skipSchemes = ["chrome://", "chrome-extension://", "about:", "javascript:", "edge://", "brave://"]
    private static let skipDomains: Set<String> = ["www.apple.com", "apple.com", "support.apple.com"]
    private static let skipURLs: Set<String> = [
        "https://www.google.com/", "http://www.google.com/",
        "https://google.com/", "http://google.com/",
    ]

    func extract(browsers: Set<String>?) -> [ProfileEntry] {
        var allBookmarks: [(url: String, title: String)] = []

        // Chromium browsers
        for (browserName, basePath) in browserPaths {
            if let filter = browsers, !filter.contains(browserName) { continue }
            guard FileManager.default.fileExists(atPath: basePath.path) else { continue }

            for profile in findProfiles(in: basePath) {
                let bmFile = profile.appendingPathComponent("Bookmarks")
                allBookmarks += extractChromiumBookmarks(bmFile)
            }
        }

        // Safari
        if browsers == nil || browsers?.contains("safari") == true {
            let bmFile = safariPath.appendingPathComponent("Bookmarks.plist")
            allBookmarks += extractSafariBookmarks(bmFile)
        }

        // Firefox
        if browsers == nil || browsers?.contains("firefox") == true {
            for profile in findFirefoxProfiles() {
                let placesFile = profile.appendingPathComponent("places.sqlite")
                allBookmarks += extractFirefoxBookmarks(placesFile)
            }
        }

        // Deduplicate by URL
        var seenURLs: [String: String] = [:]
        for bm in allBookmarks {
            if seenURLs[bm.url] == nil {
                seenURLs[bm.url] = bm.title
            }
        }

        var entries: [ProfileEntry] = []
        for (url, title) in seenURLs {
            guard let domain = extractDomain(url) else { continue }

            if let service = serviceNames[domain] {
                entries.append(ProfileEntry(
                    key: "tool:\(service)", value: title.isEmpty ? service : title,
                    tags: ["account", "tool"], source: "bookmark:\(domain)"
                ))
            } else {
                let tags = inferBookmarkTags(domain)
                entries.append(ProfileEntry(
                    key: "bookmark:\(domain)", value: title.isEmpty ? domain : title,
                    tags: tags, source: "bookmark:\(url)"
                ))
            }
        }
        return entries
    }

    // MARK: - Chromium

    private func extractChromiumBookmarks(_ file: URL) -> [(url: String, title: String)] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = json["roots"] as? [String: Any] else { return [] }

        var out: [(url: String, title: String)] = []
        for key in ["bookmark_bar", "other", "synced"] {
            if let node = roots[key] as? [String: Any] {
                walkChromiumNode(node, into: &out)
            }
        }
        return out
    }

    private func walkChromiumNode(_ node: [String: Any], into out: inout [(url: String, title: String)]) {
        if node["type"] as? String == "url", let url = node["url"] as? String {
            if !shouldSkip(url) {
                out.append((url: url, title: node["name"] as? String ?? ""))
            }
        }
        if let children = node["children"] as? [[String: Any]] {
            for child in children {
                walkChromiumNode(child, into: &out)
            }
        }
    }

    // MARK: - Safari

    private func extractSafariBookmarks(_ file: URL) -> [(url: String, title: String)] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let data = try? Data(contentsOf: file),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return []
        }

        var out: [(url: String, title: String)] = []
        walkSafariNode(plist, into: &out)
        return out
    }

    private func walkSafariNode(_ node: [String: Any], into out: inout [(url: String, title: String)]) {
        let bmType = node["WebBookmarkType"] as? String ?? ""
        if bmType == "WebBookmarkTypeLeaf", let url = node["URLString"] as? String {
            if !shouldSkip(url) {
                let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String ?? ""
                out.append((url: url, title: title))
            }
        }
        if let children = node["Children"] as? [[String: Any]] {
            for child in children {
                walkSafariNode(child, into: &out)
            }
        }
    }

    // MARK: - Firefox

    private func extractFirefoxBookmarks(_ placesFile: URL) -> [(url: String, title: String)] {
        guard let tmp = copyToTemp(placesFile) else { return [] }
        defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }

        guard let db = try? SQLiteDatabase(path: tmp.path) else { return [] }
        guard let rows = try? db.query(
            "SELECT b.title, p.url FROM moz_bookmarks b JOIN moz_places p ON b.fk = p.id WHERE b.type = 1"
        ) else { return [] }

        var out: [(url: String, title: String)] = []
        for row in rows {
            let url = row["url"] ?? ""
            let title = row["title"] ?? ""
            if !url.isEmpty && !shouldSkip(url) {
                out.append((url: url, title: title))
            }
        }
        return out
    }

    // MARK: - Helpers

    private func shouldSkip(_ url: String) -> Bool {
        if Self.skipURLs.contains(url) { return true }
        if Self.skipSchemes.contains(where: { url.hasPrefix($0) }) { return true }
        if let domain = extractDomain(url), Self.skipDomains.contains(domain) { return true }
        return false
    }

    private static let tagKeywordsForBookmarks: [String: Set<String>] = [
        "tool": ["github", "gitlab", "stackoverflow", "stackexchange", "dev", "codepen",
                 "codesandbox", "npm", "pypi", "crates", "packagist", "brew"],
        "knowledge": ["docs", "wiki", "learn", "tutorial", "guide", "course", "edu",
                      "arxiv", "scholar", "paper", "blog", "medium", "substack"],
        "social": ["twitter", "x.com", "linkedin", "facebook", "instagram", "reddit",
                   "mastodon", "threads", "tiktok", "youtube"],
    ]

    private func inferBookmarkTags(_ domain: String) -> [String] {
        var tags: Set<String> = ["knowledge"]
        let lower = domain.lowercased()
        for (tag, keywords) in Self.tagKeywordsForBookmarks {
            for kw in keywords {
                if lower.contains(kw) {
                    tags.insert(tag)
                    break
                }
            }
        }
        return Array(tags)
    }
}
