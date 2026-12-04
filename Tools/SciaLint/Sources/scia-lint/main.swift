import Foundation
import SciaLintRules
import Synchronization

// 使い方: scia-lint <リポジトリのルート>
// 違反を`パス:行:列: error: 文言 (規則)`の形式で出力し、1件でもあれば終了コード1で終了する
let root = URL(filePath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath).standardizedFileURL
let directories = ["App", "AppTests", "ShareExtension", "Packages/SciaCore/Sources", "Packages/SciaCore/Tests", "Packages/TextKit2Label/Sources"]

// 読み取れないディレクトリがあると、配下のファイルを検査しないまま通過してしまうため失敗させる
var paths: [String] = []
var unreadable: [String] = []
for directory in directories {
    let url = root.appending(path: directory)
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
          let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, errorHandler: { file, error in
              unreadable.append("error: \(file.path)を読めない: \(error)")
              return true
          }) else {
        unreadable.append("error: \(url.path)を読めない")
        continue
    }
    for case let file as URL in enumerator where file.pathExtension == "swift" {
        paths.append(String(file.standardizedFileURL.path.dropFirst(root.path.count + 1)))
    }
}
guard unreadable.isEmpty else {
    FileHandle.standardError.write(Data((unreadable.joined(separator: "\n") + "\n").utf8))
    exit(2)
}
paths = paths.filter { path in Linter.rules.contains { $0.appliesTo(path) } }.sorted()
let sources = Dictionary(uniqueKeysWithValues: paths.compactMap { path in (try? String(contentsOf: root.appending(path: path), encoding: .utf8)).map { (path, $0) } })
// セッションに所属するオブジェクトの型とUserDefaultsに書き込む型は、ファイルをまたいで型の宣言から特定する
let rules = Linter.rules(sessionOwners: SessionOwnership.ownerTypes(in: Array(sources.values)), defaultsWriters: UserDefaultsWriters.types(in: Array(sources.values)))

// SwiftPMが使うビルド済みのswift-syntaxはパーサーが遅く、逐次処理すると全体で10秒かかるため、ファイルごとに並列で検査する
let reports = Mutex([String?](repeating: nil, count: paths.count))
let failures = Mutex([String]())
DispatchQueue.concurrentPerform(iterations: paths.count) { index in
    let path = paths[index]
    let url = root.appending(path: path)
    do {
        let source = try String(contentsOf: url, encoding: .utf8)
        let lines = Linter.lint(source: source, path: path, rules: rules).map { violation in
            "\(url.path):\(violation.line):\(violation.column): error: \(violation.message) (\(violation.rule))"
        }
        reports.withLock { $0[index] = lines.joined(separator: "\n") }
    } catch {
        failures.withLock { $0.append("error: \(url.path)を読めない: \(error)") }
    }
}

// docs/app-url.mdの記載漏れは、遷移先・設定画面・外観カテゴリの宣言から一覧を集めて検査する
let destinationPath = "Packages/SciaCore/Sources/SciaCore/Navigation/AppDestination.swift"
let groupPaths = ["Packages/SciaCore/Sources/SciaCore/Settings/AppearancePage.swift", "Packages/SciaCore/Sources/SciaCore/Settings/NotificationAppearancePage.swift"]
let docsURL = root.appending(path: "docs/app-url.md")
var appURLDocs: [String] = []
if let destination = sources[destinationPath], let docs = try? String(contentsOf: docsURL, encoding: .utf8) {
    appURLDocs = AppURLDocs.missingNames(destination: destination, groupSources: groupPaths.compactMap { sources[$0] }, docs: docs).map { name in
        "\(docsURL.path):1:1: error: 開ける画面の\(name)を、docs/app-url.mdの「開ける画面」に書いていない (\(AppURLDocs.id))"
    }
} else {
    failures.withLock { $0.append("error: \(destinationPath)かdocs/app-url.mdを読めない") }
}

let failed = failures.withLock { $0 }
for failure in failed {
    FileHandle.standardError.write(Data((failure + "\n").utf8))
}
let output = reports.withLock { $0.compactMap { $0 }.filter { !$0.isEmpty } } + appURLDocs
for report in output {
    print(report)
}
exit(!failed.isEmpty ? 2 : output.isEmpty ? 0 : 1)
