// swift-tools-version: 6.0
import PackageDescription

// Foundation-only core of MacFanOverride: models, decisions and the app <-> helper contract (CoolingCore,
// CoolingContract), plus CoolingApp: the observable AppModel and its ports.
// Platform code (IOKit, AppKit, ServiceManagement) stays in the app as adapters; SwiftLint's
// core_platform_import rule keeps it out of here.
let package = Package(
    name: "MacFanOverrideKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "CoolingCore", targets: ["CoolingCore"]),
        .library(name: "CoolingContract", targets: ["CoolingContract"]),
        .library(name: "CoolingApp", targets: ["CoolingApp"]),
    ],
    targets: [
        .target(name: "CoolingContract"),
        .target(name: "CoolingCore", dependencies: ["CoolingContract"], resources: [.process("Resources")]),
        .target(name: "CoolingApp", dependencies: ["CoolingCore"], resources: [.process("Resources")]),
        .testTarget(name: "CoolingAppTests", dependencies: ["CoolingApp"]),
        .testTarget(name: "CoolingCoreTests", dependencies: ["CoolingCore"]),
        .testTarget(name: "CoolingContractTests", dependencies: ["CoolingContract"]),
    ]
)
