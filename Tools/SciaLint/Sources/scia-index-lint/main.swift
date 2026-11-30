import Foundation
import IndexStore

// 使い方: scia-index-lint <リポジトリのルート> <ビルドが書いたインデックスのフォルダー>
// 読む型（AppearanceReads）のプロパティのうち、どこからも読まないものを、ビルドが書いたインデックスで型まで突き合わせて探す（docs/appearance.mdの「設定の画面の作り方」）。
// 読む型が読んだ項目は設定の画面に並ぶので、使わないプロパティが残ると、値を変えても何も変わらない行が画面に残る。
// 名前ではなく記号（USR）で突き合わせるので、ほかの型の同じ名前のプロパティ（`size`、`text`など）の読み取りと取り違えない。
// 違反を`パス:行:列: error: 文言 (規則)`の形で出し、1つでもあれば1で終わる

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 2, let rootArgument = arguments.first, let storeArgument = arguments.last else {
    FileHandle.standardError.write(Data("使い方: scia-index-lint <リポジトリのルート> <インデックスのフォルダー>\n".utf8))
    exit(2)
}
let root = URL(filePath: rootArgument).standardizedFileURL.path
let sourceDirectories = ["App/Sources/", "ShareExtension/", "Packages/SciaCore/Sources/"].map { root + "/" + $0 }

/// Xcodeのツールチェーンにある、インデックスを読むライブラリ。
func indexStoreLibraryPath() throws -> URL {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/xcrun")
    process.arguments = ["--find", "swift"]
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    process.waitUntilExit()
    let swift = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    return URL(filePath: swift).deletingLastPathComponent().deletingLastPathComponent().appending(path: "lib/libIndexStore.dylib")
}

/// コンパイルのキャッシュを使うビルドは、インデックスに書くファイルの場所の頭を置き換える。
/// `/^src/`はアプリならリポジトリのルート、パッケージならそのフォルダー、`/^wt/`はリポジトリのルート（MakefileのCACHE_XCCONFIG）に当たる。
/// 置き換えた場所を、実際にあるファイルの場所に戻す。どこにも当たらなければnil。
/// 消したり移したりしたファイルの単位もインデックスに残るので、今はないファイルの単位もnilにする。その古い単位の読み取りで、使わなくなったプロパティを使ったことにしないため
let packageDirectories = ((try? FileManager.default.contentsOfDirectory(atPath: root + "/Packages")) ?? []).map { root + "/Packages/" + $0 }
func resolve(_ path: String) -> String? {
    let candidates: [String]
    if path.hasPrefix("/^src/") {
        let rest = path.dropFirst("/^src/".count)
        candidates = ([root] + packageDirectories).map { $0 + "/" + rest }
    } else if path.hasPrefix("/^wt/") {
        candidates = [root + "/" + path.dropFirst("/^wt/".count)]
    } else {
        candidates = [path]
    }
    return candidates.first { FileManager.default.fileExists(atPath: $0) }
}

struct Property {
    let name: String
    let file: String
    let line: Int
    let column: Int
    let parent: String
}

let library = try await IndexStoreLibrary.at(dylibPath: indexStoreLibraryPath())
let store = try library.indexStore(at: URL(filePath: storeArgument))

// 同じファイルを何度もビルドすると、古い単位も残る。ファイルごとに一番新しい単位だけを読む。古い単位の読み取りで、消したあとのプロパティを使ったことにしないため
var latestUnits: [String: (date: Date, name: String)] = [:]
try store.unitNames(sorted: false).forEach { unitName throws in
    let unit = try store.unit(named: unitName)
    guard unit.hasMainFile, let file = resolve(unit.mainFile.string) else { return .continue }
    guard sourceDirectories.contains(where: { file.hasPrefix($0) }) else { return .continue }
    if latestUnits[file].map({ $0.date < unit.modificationDate }) ?? true {
        latestUnits[file] = (unit.modificationDate, unitName.string)
    }
    return .continue
}
guard !latestUnits.isEmpty else {
    FileHandle.standardError.write(Data("error: \(storeArgument)に、アプリのソースのインデックスがない。先にmake buildする\n".utf8))
    exit(2)
}

var records: [(name: String, file: String)] = []
for (file, latest) in latestUnits {
    let unit = try store.unit(named: latest.name)
    unit.dependencies.forEach { dependency in
        if dependency.kind == .record {
            records.append((dependency.name.string, file))
        }
        return .continue
    }
}

var readTypes: Set<String> = []
var properties: [String: Property] = [:]
var readUSRs: Set<String> = []
for record in records {
    try store.record(named: record.name).occurrences.forEach { occurrence in
        let symbol = occurrence.symbol
        let roles = occurrence.roles
        if symbol.kind == .protocol, symbol.name.string == "AppearanceReads", roles.contains(.reference) {
            occurrence.relations.forEach { relation in
                if relation.roles.contains(.baseOf) { readTypes.insert(relation.symbol.usr.string) }
                return .continue
            }
        }
        guard symbol.kind == .instanceProperty else { return .continue }
        let usr = symbol.usr.string
        if roles.contains(.definition) {
            occurrence.relations.forEach { relation in
                if relation.roles.contains(.childOf) {
                    properties[usr] = Property(name: symbol.name.string, file: record.file, line: occurrence.position.line, column: occurrence.position.column, parent: relation.symbol.usr.string)
                }
                return .continue
            }
        } else if roles.contains(.reference), !roles.contains(.write) {
            // `init`で値を入れるところは書き込みなので、使ったことにしない
            readUSRs.insert(usr)
        }
        return .continue
    }
}

guard !readTypes.isEmpty else {
    FileHandle.standardError.write(Data("error: \(storeArgument)に、読む型（AppearanceReads）に適合した型のインデックスがない。先にmake buildする\n".utf8))
    exit(2)
}

let unused = properties.filter { readTypes.contains($0.value.parent) && !readUSRs.contains($0.key) }.values.sorted { ($0.file, $0.line) < ($1.file, $1.line) }
for property in unused {
    print("\(property.file):\(property.line):\(property.column): error: 読む型（AppearanceReads）のプロパティ\(property.name)を、どこからも読んでいない。使わない項目を読むと、設定の画面に効かない行が残る (unused_appearance_read)")
}
exit(unused.isEmpty ? 0 : 1)
