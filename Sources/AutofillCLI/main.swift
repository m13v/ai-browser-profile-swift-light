import Foundation
import AutofillExtractor

let args = CommandLine.arguments

// Parse optional --browsers flag
var browserFilter: Set<String>? = nil
if let idx = args.firstIndex(of: "--browsers"),
   idx + 1 < args.count {
    let names = args[(idx + 1)...].prefix(while: { !$0.hasPrefix("--") })
    browserFilter = Set(names.map { $0.lowercased() })
}

let jsonOutput = args.contains("--json")
let dbMode = args.contains("--db")
let profileMode = args.contains("--profile")
let searchQuery = args.firstIndex(of: "--search").flatMap { idx in
    idx + 1 < args.count ? args[idx + 1] : nil
}
let tagSearch: [String]? = {
    guard let idx = args.firstIndex(of: "--tags"), idx + 1 < args.count else { return nil }
    var tags: [String] = []
    for i in (idx + 1)..<args.count {
        if args[i].hasPrefix("--") { break }
        tags.append(args[i])
    }
    return tags.isEmpty ? nil : tags
}()

// If querying existing DB
if profileMode || searchQuery != nil || tagSearch != nil {
    let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
    let dbPath = "\(homeDir)/ai-browser-profile/memories.db"
    guard FileManager.default.fileExists(atPath: dbPath) else {
        print("No database found at \(dbPath). Run without --profile first to extract.")
        exit(1)
    }
    let db = try ProfileDatabase(path: dbPath)

    if let tags = tagSearch {
        let results = db.search(tags: tags, limit: 20)
        for r in results { print("\(r.key): \(r.value)") }
    } else if let query = searchQuery {
        let results = db.textSearch(query: query, limit: 15)
        for r in results { print("\(r.key): \(r.value)") }
    } else {
        print(db.profileText())
    }
    exit(0)
}

// Extract from browsers
let extractor = AutofillExtractor()
let result = extractor.extractAll(browsers: browserFilter)

// Write to DB if requested
if dbMode {
    let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
    let dbPath = "\(homeDir)/ai-browser-profile/memories.db"
    let db = try ProfileDatabase(path: dbPath)
    db.ingestProfile(result)
    print("Ingested \(result.all.count) entries into \(dbPath)")
    print()
    print(db.profileText())
    exit(0)
}

if jsonOutput {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(result.all),
       let json = String(data: data, encoding: .utf8) {
        print(json)
    }
} else {
    let grouped = result.grouped

    print("=== Browser Profile ===\n")

    func printMulti(_ title: String, _ keys: [String]) {
        var found = false
        for key in keys {
            if let vals = grouped[key], !vals.isEmpty {
                if !found {
                    print("[\(title)]")
                    found = true
                }
                if vals.count == 1 {
                    print("  \(key): \(vals[0])")
                } else {
                    print("  \(key): \(vals.joined(separator: ", "))")
                }
            }
        }
        if found { print() }
    }

    printMulti("Identity", ["first_name", "last_name", "full_name", "email", "phone",
                             "date_of_birth", "gender", "username", "company"])
    printMulti("Address", ["street_address", "address_line_2", "city", "state", "zip", "country"])
    printMulti("Payment", ["card_holder_name", "card_expiry", "card_nickname"])

    let tools = result.tools.sorted {
        (Int($0.value) ?? 0) > (Int($1.value) ?? 0)
    }.prefix(15)
    if !tools.isEmpty {
        print("[Top Tools]")
        for tool in tools {
            let name = tool.key.replacingOccurrences(of: "tool:", with: "")
            print("  \(name) (\(tool.value) visits)")
        }
        print()
    }

    let accountEntries = result.accounts.filter { $0.key.hasPrefix("account:") }
    var accountsByUser: [String: [String]] = [:]
    for entry in accountEntries {
        let domain = entry.key.replacingOccurrences(of: "account:", with: "")
        accountsByUser[entry.value, default: []].append(domain)
    }
    if !accountsByUser.isEmpty {
        print("[Accounts]")
        for (user, domains) in accountsByUser.sorted(by: { $0.value.count > $1.value.count }).prefix(10) {
            let shown = domains.prefix(6)
            let extra = domains.count > 6 ? " +\(domains.count - 6)" : ""
            print("  \(user): \(shown.joined(separator: ", "))\(extra)")
        }
        print()
    }

    let bmCount = result.bookmarks.count
    if bmCount > 0 {
        let knownServices = result.bookmarks.filter { $0.key.hasPrefix("tool:") }.count
        let unknownDomains = bmCount - knownServices
        print("[Bookmarks] \(bmCount) unique (\(knownServices) known services, \(unknownDomains) other domains)\n")
    }

    print("Total: \(result.addresses.count) address, \(result.formFields.count) form, \(result.cards.count) card, \(result.tools.count) tool, \(result.accounts.count) account, \(result.bookmarks.count) bookmark entries")
}
