// swift-tools-version: 6.0
// PaperTack shared code. The Xcode project (project.yml) consumes these
// libraries for the iOS/iPadOS and macOS app targets; the `PaperTackMac`
// executable lets the Mac app be built and run with Command Line Tools only.
import PackageDescription

let package = Package(
    name: "PaperTack",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PaperTackCore", targets: ["PaperTackCore"]),
        .library(name: "PaperTackStore", targets: ["PaperTackStore"]),
        .library(name: "PaperTackImport", targets: ["PaperTackImport"]),
        .library(name: "PaperTackRender", targets: ["PaperTackRender"]),
        .library(name: "PaperTackExport", targets: ["PaperTackExport"]),
        .library(name: "PaperTackSync", targets: ["PaperTackSync"]),
        .library(name: "PaperTackUI", targets: ["PaperTackUI"]),
        .executable(name: "PaperTackMac", targets: ["PaperTackMac"]),
    ],
    targets: [
        .target(name: "PaperTackCore"),
        .target(name: "PaperTackStore", dependencies: ["PaperTackCore"]),
        .target(name: "PaperTackImport", dependencies: ["PaperTackCore", "PaperTackStore"]),
        .target(name: "PaperTackRender", dependencies: ["PaperTackCore", "PaperTackStore"]),
        .target(name: "PaperTackExport", dependencies: ["PaperTackCore", "PaperTackStore", "PaperTackRender"]),
        // iCloud sync: the CKSyncEngine adapter, asset transfer and the
        // controller the UI observes. The merge and outbox logic it drives
        // lives in PaperTackStore, beside the data it protects.
        .target(name: "PaperTackSync", dependencies: ["PaperTackCore", "PaperTackStore"]),
        .target(
            name: "PaperTackUI",
            dependencies: ["PaperTackCore", "PaperTackStore", "PaperTackImport", "PaperTackRender", "PaperTackExport", "PaperTackSync"],
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "PaperTackMac",
            dependencies: ["PaperTackUI"],
            path: "Apps/Mac/Sources"
        ),
        // Dev tool: imports files into a library directory through the real
        // importer (used to seed Simulator and dev-app libraries).
        .executableTarget(
            name: "papertack-seed",
            dependencies: ["PaperTackCore", "PaperTackImport", "PaperTackStore"],
            path: "Tools/LibrarySeeder"
        ),
        // Synthetic fixtures shared by tests and the sample generator. Never
        // linked into an app target.
        .target(name: "PaperTackTestSupport", path: "Tests/Support"),
        .executableTarget(
            name: "papertack-samples",
            dependencies: ["PaperTackTestSupport"],
            path: "Tools/SampleGenerator"
        ),
        .testTarget(name: "PaperTackCoreTests", dependencies: ["PaperTackCore"]),
        .testTarget(name: "PaperTackStoreTests", dependencies: ["PaperTackStore"]),
        .testTarget(name: "PaperTackSyncTests", dependencies: ["PaperTackSync", "PaperTackStore", "PaperTackCore"]),
        .testTarget(name: "PaperTackImportTests", dependencies: ["PaperTackImport", "PaperTackRender", "PaperTackTestSupport"]),
        .testTarget(name: "PaperTackExportTests", dependencies: ["PaperTackExport", "PaperTackImport", "PaperTackTestSupport"]),
        .testTarget(name: "PaperTackUITests", dependencies: ["PaperTackUI", "PaperTackImport", "PaperTackTestSupport"]),
    ]
)
