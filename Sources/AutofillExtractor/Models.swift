import Foundation

/// A single extracted browser profile entry.
public struct ProfileEntry: Codable, Sendable, Hashable {
    /// Normalized key (e.g. "first_name", "email", "tool:GitHub", "account:github.com")
    public let key: String
    /// The extracted value
    public let value: String
    /// Semantic tags (e.g. ["identity"], ["address", "location"], ["account", "tool"])
    public let tags: [String]
    /// Source identifier (e.g. "autofill:arc:Default", "login:github.com", "history:github.com")
    public let source: String

    public init(key: String, value: String, tags: [String], source: String) {
        self.key = key
        self.value = value
        self.tags = tags
        self.source = source
    }
}

// Keep old name as typealias for compatibility
public typealias AutofillEntry = ProfileEntry

/// Full extraction result from all browser sources.
public struct BrowserProfile: Sendable {
    // -- Autofill --
    /// Structured address profile fields (name, email, phone, address, company)
    public var addresses: [ProfileEntry] = []
    /// Form autofill entries (typed form values with use count >= 2)
    public var formFields: [ProfileEntry] = []
    /// Credit card metadata (holder name, expiry, nickname — no card numbers)
    public var cards: [ProfileEntry] = []

    // -- History --
    /// Top tools/services detected from browsing history
    public var tools: [ProfileEntry] = []

    // -- Logins --
    /// Saved accounts (username per site) and discovered emails
    public var accounts: [ProfileEntry] = []

    // -- Bookmarks --
    /// Bookmarked services and domains
    public var bookmarks: [ProfileEntry] = []

    /// All entries combined.
    public var all: [ProfileEntry] {
        addresses + formFields + cards + tools + accounts + bookmarks
    }

    /// All unique values for a given key, preserving order of first appearance.
    public func values(forKey key: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for entry in all where entry.key == key {
            let lower = entry.value.lowercased()
            if !seen.contains(lower) {
                seen.insert(lower)
                result.append(entry.value)
            }
        }
        return result
    }

    /// Deduplicated entries: for each key, keep the first value seen.
    public var deduplicated: [String: String] {
        var result: [String: String] = [:]
        for entry in all {
            if result[entry.key] == nil {
                result[entry.key] = entry.value
            }
        }
        return result
    }

    /// All unique values grouped by key.
    public var grouped: [String: [String]] {
        var result: [String: [String]] = [:]
        var seen: [String: Set<String>] = [:]
        for entry in all {
            let lower = entry.value.lowercased()
            if seen[entry.key]?.contains(lower) != true {
                seen[entry.key, default: []].insert(lower)
                result[entry.key, default: []].append(entry.value)
            }
        }
        return result
    }
}

// Keep old name as typealias
public typealias AutofillResult = BrowserProfile
