// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "UVCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "UVCore", targets: ["UVCore"]),
    ],
    targets: [
        .target(name: "UVCore"),
        // Small CLI to print a day's numbers: `swift run uvdemo <lat> <lon> [alt] [yyyy-mm-dd]`
        .executableTarget(name: "uvdemo", dependencies: ["UVCore"]),
        .testTarget(name: "UVCoreTests", dependencies: ["UVCore"]),
    ]
)
