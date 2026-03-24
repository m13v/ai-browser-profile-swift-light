import Foundation

/// A single extracted autofill memory entry.
public struct AutofillEntry: Codable, Sendable, Hashable {
    /// Normalized key (e.g. "first_name", "email", "card_holder_name", "autofill:search_query")
    public let key: String
    /// The extracted value
    public let value: String
    /// Semantic tags (e.g. ["identity"], ["address", "location"])
    public let tags: [String]
    /// Source identifier (e.g. "autofill:arc:Default", "form:chrome:Profile 1")
    public let source: String

    public init(key: String, value: String, tags: [String], source: String) {
        self.key = key
        self.value = value
        self.tags = tags
        self.source = source
    }
}

/// Extraction result grouped by category.
public struct AutofillResult: Sendable {
    /// Structured address profile fields (name, email, phone, address, company)
    public var addresses: [AutofillEntry] = []
    /// Form autofill entries (typed form values with use count >= 2)
    public var formFields: [AutofillEntry] = []
    /// Credit card metadata (holder name, expiry, nickname — no card numbers)
    public var cards: [AutofillEntry] = []

    /// All entries combined.
    public var all: [AutofillEntry] { addresses + formFields + cards }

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
}
