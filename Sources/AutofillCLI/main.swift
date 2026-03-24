import Foundation
import AutofillExtractor

let extractor = AutofillExtractor()

// Parse optional --browsers flag
var browserFilter: Set<String>? = nil
if let idx = CommandLine.arguments.firstIndex(of: "--browsers"),
   idx + 1 < CommandLine.arguments.count {
    let names = CommandLine.arguments[(idx + 1)...].prefix(while: { !$0.hasPrefix("--") })
    browserFilter = Set(names.map { $0.lowercased() })
}

let jsonOutput = CommandLine.arguments.contains("--json")

let result = extractor.extractAll(browsers: browserFilter)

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

    // Top tools from history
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

    // Accounts from logins (group by email/username)
    let accountEntries = result.accounts.filter { $0.key.hasPrefix("account:") }
    var accountsByUser: [String: [String]] = [:]
    for entry in accountEntries {
        let domain = entry.key.replacingOccurrences(of: "account:", with: "")
        accountsByUser[entry.value, default: []].append(domain)
    }
    if !accountsByUser.isEmpty {
        print("[Accounts]")
        for (user, domains) in accountsByUser.sorted(by: { $0.value.count > $1.value.count }) {
            let shown = domains.prefix(6)
            let extra = domains.count > 6 ? " +\(domains.count - 6)" : ""
            print("  \(user): \(shown.joined(separator: ", "))\(extra)")
        }
        print()
    }

    // Bookmark count
    let bmCount = result.bookmarks.count
    if bmCount > 0 {
        let knownServices = result.bookmarks.filter { $0.key.hasPrefix("tool:") }.count
        let unknownDomains = bmCount - knownServices
        print("[Bookmarks] \(bmCount) unique (\(knownServices) known services, \(unknownDomains) other domains)\n")
    }

    print("Total: \(result.addresses.count) address, \(result.formFields.count) form, \(result.cards.count) card, \(result.tools.count) tool, \(result.accounts.count) account, \(result.bookmarks.count) bookmark entries")
}
