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

/// 今ある項目の、シンボリックリンクをたどった場所。なければnil。
func location(_ path: String) -> String? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}

/// 調べるソース。どれも、アプリのビルドがコンパイルする。テストのための共通の道具（SciaTesting）は入らないので、調べない。
let sources = Set(["App/Sources", "ShareExtension", "Packages/SciaCore/Sources/SciaCore"].flatMap { directory -> [String] in
    guard let path = location(rootArgument + "/" + directory), let files = FileManager.default.enumerator(atPath: path) else { return [] }
    return files.compactMap { $0 as? String }.filter { $0.hasSuffix(".swift") }.map { path + "/" + $0 }
})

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

struct Property {
    let name: String
    let file: String
    let line: Int
    let column: Int
    let parent: String
}

let library = try await IndexStoreLibrary.at(dylibPath: indexStoreLibraryPath())
let store = try library.indexStore(at: URL(filePath: storeArgument))

// 同じファイルを何度もビルドすると、古い単位も残る。ファイルごとに一番新しい単位だけを読む。古い単位の読み取りで、消したあとのプロパティを使ったことにしないため。
// コンパイルキャッシュを使うビルドは、ファイルをキャッシュから戻したとき、その単位を書き直さない。単位が今の中身のものか分からないので、読まない。単位に書かれるファイルの場所の頭が`/^src`などに置き換わっているので（Config/Cache.xcconfig）、sourcesのどれとも一致しない。
var latestUnits: [String: (date: Date, name: String)] = [:]
try store.unitNames(sorted: false).forEach { unitName throws in
    let unit = try store.unit(named: unitName)
    guard unit.hasMainFile, let file = location(unit.mainFile.string), sources.contains(file) else { return .continue }
    if latestUnits[file].map({ $0.date < unit.modificationDate }) ?? true {
        latestUnits[file] = (unit.modificationDate, unitName.string)
    }
    return .continue
}
// 1つでも今の中身の単位がないと、使わないプロパティを見逃したり、使っているプロパティを違反に挙げたりする。
let outdated = try sources.filter { file in
    guard let unit = latestUnits[file], let modified = try FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date else { return true }
    return unit.date < modified
}
guard outdated.isEmpty else {
    FileHandle.standardError.write(Data("error: \(outdated.count)個のソースのインデックスが、今の中身のものではない（\(outdated.sorted()[0])など）。make index-lintで、ビルドから走らせる\n".utf8))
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
    FileHandle.standardError.write(Data("error: \(storeArgument)に、読む型（AppearanceReads）に適合した型のインデックスがない。make index-lintで、ビルドから走らせる\n".utf8))
    exit(2)
}

let unused = properties.filter { readTypes.contains($0.value.parent) && !readUSRs.contains($0.key) }.values.sorted { ($0.file, $0.line) < ($1.file, $1.line) }
for property in unused {
    print("\(property.file):\(property.line):\(property.column): error: 読む型（AppearanceReads）のプロパティ\(property.name)を、どこからも読んでいない。使わない項目を読むと、設定の画面に効かない行が残る (unused_appearance_read)")
}
exit(unused.isEmpty ? 0 : 1)
