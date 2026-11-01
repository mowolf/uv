// swift-tools-version:5.9
import PackageDescription

// Batch evaluator used by the validation scripts: reads CSV rows from stdin, writes model output to stdout.
let package = Package(
    name: "Validation",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../Packages/UVCore")],
    targets: [
        .executableTarget(name: "uvbatch", dependencies: [.product(name: "UVCore", package: "UVCore")]),
    ]
)
