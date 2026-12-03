// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TestFlightSettings",
    platforms: [.macOS(.v26)],
    dependencies: [.package(path: "../../Packages/SciaCore")],
    targets: [
        .executableTarget(
            name: "settings-paths",
            dependencies: [.product(name: "SciaCore", package: "SciaCore")]
        ),
    ]
)
