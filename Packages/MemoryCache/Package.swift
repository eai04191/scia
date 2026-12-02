// swift-tools-version: 6.2
import PackageDescription

// Sciaに依存しない、メモリに持つキャッシュ。SciaCoreとアプリが使う。SciaCoreに依存しないことを、パッケージを分けてコンパイラーで守る
let swiftSettings: [SwiftSetting] = [
    .treatAllWarnings(as: .error, Context.environment["SCIA_STRICT_WARNINGS"] == "YES" ? nil : .when(configuration: .debug)),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

let package = Package(
    name: "MemoryCache",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "MemoryCache", targets: ["MemoryCache"]),
    ],
    targets: [
        .target(
            name: "MemoryCache",
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "MemoryCacheTests",
            dependencies: ["MemoryCache"],
            swiftSettings: swiftSettings
        ),
    ]
)
