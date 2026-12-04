// swift-tools-version: 6.2
import PackageDescription

// SwiftLintの独自規則は正規表現でしか書けず、引数を複数行に分けた書き方や、括弧の入れ子を見分けられない。
// 呼び出しや文字列の補間の形で決まる規則は、ここで構文木を読んで調べる。型は分からないので、名前で見分けるところは正規表現の規則と変わらない
let package = Package(
    name: "SciaLint",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "scia-lint", targets: ["scia-lint"]),
        .executable(name: "scia-index-lint", targets: ["scia-index-lint"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0"),
        // ビルドが書いたインデックスを読む。インデックスの形を書いたコンパイラーに合わせ、Xcodeと同じSwift 6.4.2のバージョンにする
        .package(url: "https://github.com/swiftlang/indexstore-db.git", revision: "64aa0b26913249c4e7c21d351a215fba02702003"),
    ],
    targets: [
        .target(
            name: "SciaLintRules",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ]
        ),
        .executableTarget(
            name: "scia-lint",
            dependencies: ["SciaLintRules"]
        ),
        .executableTarget(
            name: "scia-index-lint",
            dependencies: [.product(name: "IndexStore", package: "indexstore-db")]
        ),
        .testTarget(
            name: "SciaLintRulesTests",
            dependencies: ["SciaLintRules"]
        ),
    ]
)
