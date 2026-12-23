// swift-tools-version:5.9
//
// CookieBeam iOS SDK (preview, GitHub issue #1311).
//
// Mirrors the Android core in `sdks/android/consent-core`: the same v1 config
// contract, decision rules, storage layout and consent log. No third-party
// dependencies. macOS is listed only so `swift test` runs on a Mac host; the
// supported app platform is iOS 15+.
//
// The module is `CookieBeam` (not `CookieBeamConsent`) so it never shares a
// name with the `CookieBeamConsent` class, which would break module-qualified
// names and binary (XCFramework) distribution.

import PackageDescription

// SwiftUI exists only on Apple platforms. On Linux (the self-hosted CI runners, while macOS
// runners are blocked by #1664) the manifest keeps the headless core and its tests, so
// `swift test` there checks the shared contract, decisions, storage and consent sync.
#if canImport(Darwin)
let appleOnlyDependencies: [Package.Dependency] = [.package(url: "https://github.com/prebid/prebid-mobile-ios-sdk.git", exact: "3.4.1")]
let appleOnlyProducts: [Product] = [
    // Minimal SwiftUI consent sheet rendered from the config.
    .library(name: "CookieBeamUI", targets: ["CookieBeamUI"]),
]
let appleOnlyTargets: [Target] = [
    // iOS-only consumer; declared on macOS hosts, never linked into either library product.
    .testTarget(name: "CookieBeamPrebidTests", dependencies: [
        "CookieBeam",
        .product(name: "PrebidMobile", package: "prebid-mobile-ios-sdk", condition: .when(platforms: [.iOS])),
    ], path: "Tests/CookieBeamPrebidTests"),
    .target(
        name: "CookieBeamUI",
        dependencies: ["CookieBeam"],
        path: "Sources/CookieBeamUI"
    ),
    // Sample app. `swift build` compiles it on macOS (CI); for an iOS
    // simulator run, generate the Xcode project in Examples/CookieBeamSample.
    .executableTarget(
        name: "CookieBeamSample",
        dependencies: ["CookieBeam", "CookieBeamUI"],
        path: "Examples/CookieBeamSample/Sources"
    ),
    .testTarget(
        name: "CookieBeamUITests",
        dependencies: ["CookieBeam", "CookieBeamUI"],
        path: "Tests/CookieBeamUITests"
    ),
]
#else
let appleOnlyDependencies: [Package.Dependency] = []
let appleOnlyProducts: [Product] = []
let appleOnlyTargets: [Target] = []
#endif

let package = Package(
    name: "CookieBeam",
    platforms: [
        .iOS(.v15),
        .tvOS(.v15),
        .macOS(.v12),
    ],
    products: [
        // Headless core: config, decisions, storage, consent log, Consent Mode v2, UI view models.
        .library(name: "CookieBeam", targets: ["CookieBeam"]),
    ] + appleOnlyProducts,
    dependencies: appleOnlyDependencies,
    targets: [
        .target(
            name: "CookieBeam",
            path: "Sources/CookieBeam",
            resources: [.copy("PrivacyInfo.xcprivacy"), .copy("TCFResources")]
        ),
        .testTarget(
            name: "CookieBeamTests",
            dependencies: ["CookieBeam"],
            path: "Tests/CookieBeamTests"
        ),
    ] + appleOnlyTargets
)
