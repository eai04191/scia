// swift-tools-version: 6.2
import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .treatAllWarnings(as: .error, Context.environment["SCIA_STRICT_WARNINGS"] == "YES" ? nil : .when(configuration: .debug)),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

let package = Package(
    name: "SciaCore",
    defaultLocalization: "ja",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "SciaCore", targets: ["SciaCore"]),
        // テストだけが使う、時間の長さに頼らずに順を作る道具。SciaCoreのテストとアプリのテストで共有する
        .library(name: "SciaTesting", targets: ["SciaTesting"]),
    ],
    dependencies: [
        .package(path: "../MemoryCache"),
        // 設定の保存の形（docs/settings-storage.md）。版を固定し、生成したコードとProto/の.protoをこの版で作る
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.41.0"),
    ],
    targets: [
        // シグナルハンドラーから触るクラッシュの記録。docs/crash-quarantine.md
        // Cのターゲットのmodulemapは、includeに手書きで置く。SwiftPMが生成するとDerivedDataに置かれ、そのパスがコンパイルキャッシュのキーに入るので、DerivedDataが替わると依存するターゲットのコンパイルがキャッシュに当たらない
        .target(name: "CCrashMark"),
        .target(name: "CCrashMarkTesting", dependencies: ["CCrashMark"]),
        .target(
            name: "SciaCore",
            dependencies: ["MemoryCache", "CCrashMark", .product(name: "SwiftProtobuf", package: "swift-protobuf")],
            resources: [.copy("Auth/Resources/known-servers.txt"), .copy("EmojiPalette/Resources/standard-emoji.json"), .copy("SymbolPalette/Resources/symbols.json"), .copy("Settings/Resources/menu-defaults.json"), .process("Localizable.xcstrings")],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "SciaTesting",
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "SciaCoreTests",
            dependencies: ["SciaCore", "SciaTesting", "CCrashMarkTesting", .product(name: "SwiftProtobuf", package: "swift-protobuf")],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftSettings
        ),
    ]
)
