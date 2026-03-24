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
    // Human-readable output
    let deduped = result.deduplicated

    print("=== Autofill Profile ===\n")

    // Group by category
    let identityKeys = ["first_name", "last_name", "full_name", "email", "phone",
                        "date_of_birth", "gender", "username", "company"]
    let addressKeys = ["street_address", "address_line_2", "city", "state", "zip", "country"]
    let paymentKeys = ["card_holder_name", "card_expiry", "card_nickname"]

    func printSection(_ title: String, _ keys: [String]) {
        var found = false
        for key in keys {
            if let val = deduped[key] {
                if !found {
                    print("[\(title)]")
                    found = true
                }
                print("  \(key): \(val)")
            }
        }
        if found { print() }
    }

    printSection("Identity", identityKeys)
    printSection("Address", addressKeys)
    printSection("Payment", paymentKeys)

    // Unmapped autofill fields
    let unmapped = deduped.filter { $0.key.hasPrefix("autofill:") }
    if !unmapped.isEmpty {
        print("[Other Form Fields]")
        for (key, val) in unmapped.sorted(by: { $0.key < $1.key }) {
            print("  \(key): \(val)")
        }
        print()
    }

    print("Total: \(result.addresses.count) address fields, \(result.formFields.count) form fields, \(result.cards.count) card entries")
}
