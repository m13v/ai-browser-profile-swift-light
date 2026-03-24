// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "AutofillExtractor",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "AutofillExtractor", targets: ["AutofillExtractor"]),
        .executable(name: "autofill-cli", targets: ["AutofillCLI"]),
    ],
    targets: [
        .target(name: "AutofillExtractor"),
        .executableTarget(name: "AutofillCLI", dependencies: ["AutofillExtractor"]),
        .testTarget(name: "AutofillExtractorTests", dependencies: ["AutofillExtractor"]),
    ]
)
