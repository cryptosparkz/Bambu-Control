// swift-tools-version: 6.0
import PackageDescription

#if os(macOS)
let platformExcludes: [String] = ["OfflineCheck"]
#else
// Only the protocol, safety and presentation logic is portable.
let platformExcludes = ["Network", "UI", "App"]
#endif

let package = Package(
    name: "BambuControl",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "BambuControl", path: "Sources", exclude: platformExcludes),
        .testTarget(name: "BambuControlTests", dependencies: ["BambuControl"],
                    path: "Tests", exclude: ["Fixtures"])
    ],
    swiftLanguageModes: [.v5]
)
