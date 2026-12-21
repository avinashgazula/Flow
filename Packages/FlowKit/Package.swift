// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "FlowKit",
    platforms: [.iOS(.v17), .macOS(.v14), .tvOS(.v17)],
    products: [
        .library(name: "FlowKit", targets: ["FlowKit", "FlowCrash"]),
    ],
    targets: [
        // Optimized in debug builds too. The remuxer builds every segment and re-encodes decoded sound as it plays, and
        // unoptimized Swift does that slower than real time: the simulator and CI, which run debug builds, couldn't keep
        // a DTS soundtrack going. (`@_optimize(speed)` doesn't help in an unoptimized build, which can't inline the
        // standard library's array code.)
        .target(name: "FlowKit", dependencies: ["FlowCrash"], swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        // What runs inside a crashing app, where next to nothing is safe to call. Does nothing on Linux.
        .target(name: "FlowCrash"),
        .testTarget(name: "FlowKitTests", dependencies: ["FlowKit", "FlowCrash"], resources: [.copy("Resources")]),
    ]
)
