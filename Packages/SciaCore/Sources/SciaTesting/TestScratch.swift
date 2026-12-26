public import Foundation
public import Testing
import Synchronization

/// テストの間だけ使う一時ファイルと設定。`.scratch`を付けたテストが終わったら消す。
///
/// テストは毎回違う名前で作るため、消さないと走らせるたびに溜まる。アプリのテストはアプリと同じコンテナを使うので、端末のtmpと
/// Library/Preferencesに、SciaCoreのテストはMacのユーザーのtmpとLibrary/Preferencesに、何万も残っていた。
///
/// テストの終わりに消しても、消し切れないものがある。設定は、iOSのシミュレーターでは消す前に書き出させても、少しあとに書き出しが届いてplistが戻った。
/// 一時ファイルも、テストのあとに裏で動き続けた処理が、消したあとに作り直すことがある。そのため名前にプロセスIDを入れ、
/// そのプロセスで最初に`.scratch`のテストを始める前に、終わったプロセスが残したものを消す。残るのは、直前に走らせた分のうち消し切れなかったものだけになる。
/// 走っているプロセスのものは消さない。Macでは、ほかのworktreeで同時に走っているテストと、tmpとLibrary/Preferencesを共有するため。
public enum TestScratch {
    @TaskLocal static var registry: Registry?

    static let prefix = "TestScratch"

    /// 一時フォルダーの中の、`name`で始まる名前の場所。ファイルにもフォルダーにも使える。作るのは使う側で行う。
    /// - Parameter pathExtension: ファイルの拡張子。形式を拡張子から決める処理に渡すときに付ける。
    public static func url(_ name: String, pathExtension: String? = nil, sourceLocation: SourceLocation = #_sourceLocation) -> URL {
        let fileName = "\(prefix)-\(getpid())-\(name)-\(UUID().uuidString)" + (pathExtension.map { ".\($0)" } ?? "")
        let url = URL.temporaryDirectory.appending(path: fileName)
        register(.item(url), sourceLocation: sourceLocation)
        return url
    }

    /// 空の設定。メモリーにだけ持つ。`name`は、テストが失敗したときに残す中身の名前になる。
    /// テストごとに本物の保存先を作らない。Macの`cfprefsd`は、保存先を1つ作るごとに`~/Library/Preferences`を1つ開き、長いと十数秒は閉じない。開けるのは512個までで、
    /// SciaCoreのテストが1回に約1500個を続けて作ったときは上限に達し、すべてのアプリの設定が、`cfprefsd`を終了するまで読み書きできなくなった。
    public static func defaults(_ name: String, sourceLocation: SourceLocation = #_sourceLocation) -> UserDefaults {
        guard let defaults = MemoryDefaults(suiteName: "\(prefix).\(getpid()).memory") else {
            preconditionFailure("テスト用の設定を作れませんでした")
        }
        register(.memory(name, defaults.storage), sourceLocation: sourceLocation)
        return defaults
    }

    /// `name`で始まる、設定の保存先の名前。保存先の中身を名前で読むテスト（`persistentDomain(forName:)`）と、保存先を作り直して読むテストだけが使う。ほかは`defaults(_:)`を使う。
    public static func suiteName(_ name: String, sourceLocation: SourceLocation = #_sourceLocation) -> String {
        let suite = "\(prefix).\(getpid()).\(name).\(UUID().uuidString)"
        register(.defaults(suite), sourceLocation: sourceLocation)
        return suite
    }

    /// `.scratch`の外で作ったときは、消せないまま残るので、テストを失敗にする。テストの実行ごと止めると、ほかのテストの結果まで見えなくなるため、止めはしない。
    private static func register(_ item: Item, sourceLocation: SourceLocation) {
        guard let registry else {
            Issue.record("TestScratchを使うテストには、テストかスイートに`.scratch`を付ける", sourceLocation: sourceLocation)
            return
        }
        registry.add(item)
    }

    /// 終わったプロセスが残した一時ファイルと設定の保存先を消す。プロセスごとに一度だけ、最初の`.scratch`のテストを始める前に行う。
    static let leftoversRemoved: Void = {
        removeLeftovers(in: URL.temporaryDirectory, separator: "-", suffix: "")
        removeLeftovers(in: URL.libraryDirectory.appending(path: "Preferences"), separator: ".", suffix: ".plist")
    }()

    static func removeLeftovers(in folder: URL, separator: String, suffix: String) {
        let head = prefix + separator
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) else { return }
        for name in names where name.hasPrefix(head) && name.hasSuffix(suffix) {
            guard let pid = Int32(name.dropFirst(head.count).prefix { $0 != Character(separator) }), !isRunning(pid) else { continue }
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    /// `pid`のプロセスが走っているか。ほかのアプリのプロセスに送る権限がなく`EPERM`になるときも、走っている。
    private static func isRunning(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    enum Item {
        case item(URL)
        case defaults(String)
        case memory(String, MemoryDefaults.Storage)
    }

    final class Registry: Sendable {
        private let items = Mutex<[Item]>([])

        func add(_ item: Item) {
            items.withLock { $0.append(item) }
        }

        func captureFiles(emit: @Sendable (Data, String) -> Void) {
            let items = items.withLock { $0 }
            var manifest: [String] = []
            for (index, item) in items.enumerated() {
                let url: URL
                switch item {
                case .item(let value): url = value
                case .defaults(let suite):
                    CFPreferencesAppSynchronize(suite as CFString)
                    url = URL.libraryDirectory.appending(path: "Preferences/\(suite).plist")
                case .memory(let name, let storage):
                    if let data = try? PropertyListSerialization.data(fromPropertyList: storage.dictionary, format: .xml, options: 0) {
                        emit(data, "scratch-\(index)-\(name).plist")
                        manifest.append("scratch-\(index)-\(name).plist: メモリーに持つ設定")
                    }
                    continue
                }
                let files: [URL]
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    let errors = Mutex<[String]>([])
                    guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], errorHandler: { failedURL, error in
                        errors.withLock { $0.append("列挙できませんでした: \(failedURL.path): \(error)") }
                        return true
                    }) else {
                        manifest.append("列挙できませんでした: \(url.path)")
                        continue
                    }
                    files = enumerator.compactMap { $0 as? URL }.sorted { $0.path < $1.path }
                    manifest += errors.withLock { $0 }
                } else {
                    files = [url]
                }
                for (fileIndex, file) in files.enumerated() {
                    do {
                        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                        guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                        let name = "scratch-\(index)-\(fileIndex)-\(file.lastPathComponent)"
                        emit(try Data(contentsOf: file), name)
                        manifest.append("\(name): \(file.path)")
                    } catch {
                        manifest.append("保存できませんでした: \(file.path): \(error)")
                    }
                }
            }
            emit(Data(manifest.joined(separator: "\n").utf8), "scratch-files.txt")
        }

        /// 作ったものを消す。設定は、まだファイルに書き出していない値を書き出させてから、plistのファイルを消す。
        /// 書き出す前に消すと、あとでまとめて書き出したときにplistが戻る（iOSのシミュレーターでは、10秒おきにまとめて書き出して戻った）。
        /// 値を消す`removePersistentDomain`は呼ばない。呼ぶと、あとから空のplistが書き戻された（macOSで、プロセスが終わるときに戻るのを確かめた）。
        func removeAll() {
            let items = items.withLock { $0 }
            for item in items {
                switch item {
                case .item(let url):
                    try? FileManager.default.removeItem(at: url)
                case .defaults(let suite):
                    CFPreferencesAppSynchronize(suite as CFString)
                    let plist = URL.libraryDirectory.appending(path: "Preferences/\(suite).plist")
                    try? FileManager.default.removeItem(at: plist)
                case .memory:
                    break
                }
            }
        }
    }
}

/// テストが終わったら、テストの中で`TestScratch`で作ったものを消すトレイト。スイートに付けると、その中のテストごとに消す。
public struct TestScratchTrait: SuiteTrait, TestTrait, TestScoping {
    public var isRecursive: Bool { true }

    public func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        TestScratch.leftoversRemoved
        let registry = TestScratch.Registry()
        defer { registry.removeAll() }
        try await TestScratch.$registry.withValue(registry) {
            let diagnostics = TestDiagnostics.current ?? TestDiagnostics()
            try await diagnostics.withScope(for: test, testCase: testCase, scratch: registry) {
                do {
                    try await function()
                } catch is ExpectationFailedError {
                    // #requireはすでに失敗を記録している。
                } catch {
                    // 外へ投げると、失敗の記録より先にscratchが消えるため、このscopeで記録する。
                    Issue.record(error)
                }
            }
        }
    }
}

extension Trait where Self == TestScratchTrait {
    /// テストが終わったら、`TestScratch`で作った一時ファイルと設定の保存先を消す。
    public static var scratch: Self { TestScratchTrait() }
}
