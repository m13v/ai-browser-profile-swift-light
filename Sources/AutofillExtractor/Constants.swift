import Foundation

/// Chromium address_type_tokens type codes → (key, tags)
let addressTypeMap: [Int: (key: String, tags: [String])] = [
    3:  ("first_name",      ["identity"]),
    5:  ("last_name",       ["identity"]),
    7:  ("full_name",       ["identity"]),
    9:  ("email",           ["identity", "email", "communication"]),
    14: ("phone",           ["identity", "phone", "communication"]),
    33: ("city",            ["address", "location"]),
    34: ("state",           ["address", "location"]),
    35: ("zip",             ["address", "location"]),
    36: ("country",         ["address", "location"]),
    60: ("company",         ["identity", "company", "work"]),
    77: ("street_address",  ["address", "location"]),
    79: ("address_line_2",  ["address", "location"]),
]

/// Known autofill form field names → (normalized key, tags)
let autofillFieldMap: [String: (key: String, tags: [String])] = [
    // Email
    "email":              ("email",           ["identity", "email", "communication"]),
    "e-mail":             ("email",           ["identity", "email", "communication"]),
    "email_address":      ("email",           ["identity", "email", "communication"]),
    "emailaddress":       ("email",           ["identity", "email", "communication"]),
    "email-form-field":   ("email",           ["identity", "email", "communication"]),
    // Name
    "name":               ("full_name",       ["identity"]),
    "fullname":           ("full_name",       ["identity"]),
    "full_name":          ("full_name",       ["identity"]),
    "full-name":          ("full_name",       ["identity"]),
    "firstname":          ("first_name",      ["identity"]),
    "first_name":         ("first_name",      ["identity"]),
    "first-name":         ("first_name",      ["identity"]),
    "given-name":         ("first_name",      ["identity"]),
    "lastname":           ("last_name",       ["identity"]),
    "last_name":          ("last_name",       ["identity"]),
    "last-name":          ("last_name",       ["identity"]),
    "family-name":        ("last_name",       ["identity"]),
    // Phone
    "phone":              ("phone",           ["identity", "phone", "communication"]),
    "tel":                ("phone",           ["identity", "phone", "communication"]),
    "telephone":          ("phone",           ["identity", "phone", "communication"]),
    "mobile":             ("phone",           ["identity", "phone", "communication"]),
    "phonenumber":        ("phone",           ["identity", "phone", "communication"]),
    "phone_number":       ("phone",           ["identity", "phone", "communication"]),
    "mobilenumber":       ("phone",           ["identity", "phone", "communication"]),
    // Address
    "city":               ("city",            ["address", "location"]),
    "state":              ("state",           ["address", "location"]),
    "zip":                ("zip",             ["address", "location"]),
    "zipcode":            ("zip",             ["address", "location"]),
    "postal":             ("zip",             ["address", "location"]),
    "postalcode":         ("zip",             ["address", "location"]),
    "postal_code":        ("zip",             ["address", "location"]),
    "country":            ("country",         ["address", "location"]),
    "address":            ("street_address",  ["address", "location"]),
    "street":             ("street_address",  ["address", "location"]),
    "address1":           ("street_address",  ["address", "location"]),
    // Work
    "company":            ("company",         ["identity", "company", "work"]),
    "companyname":        ("company",         ["identity", "company", "work"]),
    "company_name":       ("company",         ["identity", "company", "work"]),
    "organization":       ("company",         ["identity", "company", "work"]),
    // Account
    "username":           ("username",        ["identity", "account", "credential"]),
    "login":              ("username",        ["identity", "account", "credential"]),
    "identifier":         ("username",        ["identity", "account", "credential"]),
    // Personal
    "dob":                ("date_of_birth",   ["identity"]),
    "dateofbirth":        ("date_of_birth",   ["identity"]),
    "date_of_birth":      ("date_of_birth",   ["identity"]),
    "date-of-birth":      ("date_of_birth",   ["identity"]),
    "birth-date":         ("date_of_birth",   ["identity"]),
    "birthdate":          ("date_of_birth",   ["identity"]),
    "birthday":           ("date_of_birth",   ["identity"]),
    "gender":             ("gender",          ["identity"]),
    "sex":                ("gender",          ["identity"]),
]

/// Keywords in field names → tags (for unmapped fields)
let tagKeywords: [String: [String]] = [
    "identity":      ["birth", "dob", "gender", "sex", "name", "first", "last", "middle",
                      "suffix", "passport", "nationality", "citizen", "ssn"],
    "travel":        ["travel", "flyer", "frequent", "airline", "seat", "meal", "tsa",
                      "known_traveler", "traveler", "passenger", "boarding", "flight", "loyalty"],
    "address":       ["address", "street", "city", "state", "zip", "postal", "country", "apt"],
    "payment":       ["card", "payment", "billing", "cvv", "expir"],
    "communication": ["email", "phone", "tel", "mobile", "fax"],
    "account":       ["username", "login", "password", "account"],
    "work":          ["company", "organization", "employer", "job", "title", "occupation"],
]

/// Chromium browser data directories on macOS
let browserPaths: [(name: String, path: URL)] = {
    let appSupport = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support")
    return [
        ("arc",   appSupport.appendingPathComponent("Arc/User Data")),
        ("chrome", appSupport.appendingPathComponent("Google/Chrome")),
        ("brave", appSupport.appendingPathComponent("BraveSoftware/Brave-Browser")),
        ("edge",  appSupport.appendingPathComponent("Microsoft Edge")),
    ]
}()

// MARK: - Field Name Cleaning

/// Clean a raw autofill field name to a normalized key.
func cleanFieldName(_ raw: String) -> String {
    var field = raw.trimmingCharacters(in: .whitespaces)

    // Extract last segment of dotted paths
    if field.contains(".") {
        field = String(field.split(separator: ".").last ?? Substring(field))
    }

    // Strip array indices like [0]
    field = field.replacingOccurrences(of: #"\[\d+\]"#, with: "", options: .regularExpression)

    // Strip leading numeric prefixes like "1-"
    field = field.replacingOccurrences(of: #"^[\d]+-"#, with: "", options: .regularExpression)
    field = field.replacingOccurrences(of: #"^[\d]+-[\d]+/"#, with: "", options: .regularExpression)

    // Strip trailing ID suffixes like "-mercury-utils-id-304"
    field = field.replacingOccurrences(of: #"-[a-z]+-[a-z]+-[a-z]+-\d+$"#, with: "", options: .regularExpression)

    // Lowercase and normalize separators
    field = field.lowercased().trimmingCharacters(in: .whitespaces)
    field = field.replacingOccurrences(of: #"[-/]"#, with: "_", options: .regularExpression)

    return field
}

/// Returns true if the field name is noise (UUIDs, timestamps, selectors, etc.)
func isNoiseField(_ raw: String) -> Bool {
    let patterns: [String] = [
        #"^[0-9a-f]{8}-[0-9a-f]{4}-"#,                   // UUID
        #"^\d+$"#,                                         // Pure digits
        #"^\d{10,}$"#,                                     // Timestamp
        #"^(selectors\.|role:|#\d)"#,                      // CSS selectors
        #"^cell[-_]\d+[-_]\d+"#,                           // Spreadsheet cells
        #"^(react_aria|emoji_popover|_\drif_|docs_findandreplace|input\d+_\d+|single_line_text_form_component|single_typeahead_entity_form_component)"#,
        #"^(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)\s+\d{4}$"#,  // Month year
    ]
    return patterns.contains { raw.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
}

/// Infer tags from a cleaned field name using keyword matching.
func inferTags(_ field: String) -> [String] {
    var tags = Set<String>()
    for (tag, keywords) in tagKeywords {
        for kw in keywords {
            if field.contains(kw) {
                tags.insert(tag)
                break
            }
        }
    }
    return tags.isEmpty ? ["autofill"] : Array(tags)
}
