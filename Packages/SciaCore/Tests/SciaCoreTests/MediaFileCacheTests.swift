import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

@Suite(.scratch)
struct MediaFileCacheTests {
    private struct Directories {
        let root = TestScratch.url("MediaFileCacheTests")
        var cache: URL { root.appending(path: "cache") }
        var sharing: URL { root.appending(path: "sharing") }

        /// - Parameter clock: 最終アクセス日時を決める時計。LRU順を検証するテストではアクセスごとに進める。
        func makeCache(sizeLimit: Int = 1_024 * 1_024, clock: TestClock = TestClock()) -> MediaFileCache {
            MediaFileCache(directory: cache, sharingDirectory: sharing, sizeLimit: sizeLimit) { clock.date }
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func url(_ name: String) throws -> URL {
        try #require(URL(string: "https://files.example.social/original/\(name)"))
    }

    /// 永続化を検証する。再生成したキャッシュインスタンスからも、保存したファイルを同じファイル名のまま取得できる。
    @Test func keepsFilesAcrossInstances() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let data = Data("movie".utf8)
        _ = try await directories.makeCache().store(data, named: "a.mp4", for: try url("a"), generation: 0)

        let file = try #require(await directories.makeCache().file(for: try url("a")))

        #expect(file.lastPathComponent == "a.mp4")
        #expect(try Data(contentsOf: file) == data)
        #expect(await directories.makeCache().file(for: try url("b")) == nil)
    }

    /// ログアウト時（removeAll）にキャッシュファイルと共有用コピーをすべて削除する。削除後も新しく保存できる。
    @Test func removesAllFilesAndSharingCopies() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let cache = directories.makeCache()
        _ = try await cache.store(Data("photo".utf8), named: "a.jpg", for: try url("a"), generation: 0)
        let copy = try #require(try await cache.copyForSharing(for: try url("a")))

        await cache.removeAll()

        #expect(await cache.file(for: try url("a")) == nil)
        #expect(!FileManager.default.fileExists(atPath: copy.path()))
        _ = try await cache.store(Data("next".utf8), named: "b.jpg", for: try url("b"), generation: await cache.generation)
        #expect(await cache.file(for: try url("b")) != nil)
    }

    /// ファイル名はURLやサーバーレスポンスから生成するため、パス区切りや`..`が含まれていても、URLごとのディレクトリ外には保存しない。
    @Test func keepsFileInsideItsFolderWhateverTheName() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let cache = directories.makeCache()

        for (index, name) in ["../../escaped.mp4", "..", ".", "", ".partial-x"].enumerated() {
            let file = try await cache.store(Data("movie".utf8), named: name, for: try url("a\(index)"), generation: await cache.generation)

            #expect(file.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == directories.cache.standardizedFileURL, "\(name)を\(file.path)に置きました")
            #expect(!file.lastPathComponent.hasPrefix("."))
            // macOSでは一時ディレクトリの`/var`が`/private/var`へのシンボリックリンクになっており、取得したURLは解決後のパスで返るため、シンボリックリンクを解決してから比較する。
            #expect(await cache.file(for: try url("a\(index)"))?.resolvingSymlinksInPath() == file.resolvingSymlinksInPath())
        }
        #expect(!FileManager.default.fileExists(atPath: directories.root.appending(path: "escaped.mp4").path))
    }

    /// ダウンロードした一時ファイルは、メモリに読み込まずファイル移動で保存する。
    @Test func storesByMovingFile() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let source = directories.root.appending(path: "download.tmp")
        try FileManager.default.createDirectory(at: directories.root, withIntermediateDirectories: true)
        try Data("movie".utf8).write(to: source)

        let file = try await directories.makeCache().store(movingFile: source, named: "a.mp4", for: try url("a"), generation: 0)

        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(try Data(contentsOf: file) == Data("movie".utf8))
    }

    /// 合計サイズが上限を超えたら、最終アクセスが古い順に上限の70%以下になるまで削除する。最近アクセスしたファイルは残る。
    @Test func trimsLeastRecentlyUsedFiles() async throws {
        let directories = Directories()
        defer { directories.remove() }
        // ブロックサイズ（4KB）単位でサイズが丸められないよう、十分に大きいファイルでテストする。
        let size = 100 * 1_024
        let clock = TestClock()
        let cache = directories.makeCache(sizeLimit: size * 3 + size / 2, clock: clock)
        for name in ["a", "b", "c"] {
            _ = try await cache.store(Data(count: size), named: name, for: try url(name), generation: 0)
            clock.advance(by: .seconds(1))
        }
        // aにアクセスして、bを最も古い状態にする。
        _ = await cache.file(for: try url("a"))
        clock.advance(by: .seconds(1))

        _ = try await cache.store(Data(count: size), named: "d", for: try url("d"), generation: 0)

        #expect(await cache.contains(try url("b")) == false)
        #expect(await cache.contains(try url("c")) == false)
        #expect(await cache.contains(try url("a")))
        #expect(await cache.contains(try url("d")))
    }

    /// データを読み込んだファイルも最近使用したものとして残す。データ読み込みは直列キューを待たずに行うが、最終アクセス日時は同様に更新する。
    @Test func readingDataMarksFileAsRecentlyUsed() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let size = 100 * 1_024
        let clock = TestClock()
        let cache = directories.makeCache(sizeLimit: size * 3 + size / 2, clock: clock)
        for name in ["a", "b", "c"] {
            _ = try await cache.store(Data(count: size), named: name, for: try url(name), generation: 0)
            clock.advance(by: .seconds(1))
        }
        #expect(await cache.data(for: try url("a"))?.count == size)
        clock.advance(by: .seconds(1))

        _ = try await cache.store(Data(count: size), named: "d", for: try url("d"), generation: 0)

        #expect(await cache.contains(try url("a")))
        #expect(await cache.contains(try url("b")) == false)
    }

    /// 保存処理中に並行する読み込みが他ファイルのアクセス日時を更新しても、保存したばかりのファイルはトリミング対象から除外する。
    /// 保存処理中のみ古い日時を返す時計を使って、保存ファイルのタイムスタンプが最新にならない状況を再現する。
    @Test func keepsJustStoredFileEvenIfAnotherFileWasUsedLater() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let size = 100 * 1_024
        let clock = TestClock()
        let storing = Mutex(false)
        let base = clock.date
        let cache = MediaFileCache(directory: directories.cache, sharingDirectory: directories.sharing, sizeLimit: size * 3 + size / 2) {
            storing.withLock { $0 } ? base.addingTimeInterval(-60) : clock.date
        }
        for name in ["a", "b", "c"] {
            _ = try await cache.store(Data(count: size), named: name, for: try url(name), generation: 0)
            clock.advance(by: .seconds(1))
        }

        storing.withLock { $0 = true }
        let stored = try await cache.store(Data(count: size), named: "d", for: try url("d"), generation: 0)

        #expect(FileManager.default.fileExists(atPath: stored.path))
        #expect(await cache.contains(try url("d")))
    }

    /// 未保存のURLと削除済みのURLに対して`data(for:)`はnilを返す。
    @Test func readingDataOfMissingFileReturnsNil() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let cache = directories.makeCache()
        #expect(await cache.data(for: try url("a")) == nil)
        _ = try await cache.store(Data("a".utf8), named: "a", for: try url("a"), generation: 0)
        #expect(await cache.data(for: try url("a")) == Data("a".utf8))

        await cache.remove(try url("a"))

        #expect(await cache.data(for: try url("a")) == nil)
    }

    /// 合計サイズが上限未満の間は、保存のたびにキャッシュ内の全ファイルをスキャンしない。カスタム絵文字画像のように数千件を保存する際、毎回全走査するのを避けるため。
    /// インスタンス生成後の初回保存時のみ、前回起動時に保存された分を集計するため1度スキャンする。
    @Test func scansAllFilesOnlyWhenOverLimit() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let size = 100 * 1_024
        let cache = directories.makeCache(sizeLimit: size * 3 + size / 2)

        for name in ["a", "b", "c"] {
            _ = try await cache.store(Data(count: size), named: name, for: try url(name), generation: 0)
        }
        #expect(await cache.scanCount == 1)

        _ = try await cache.store(Data(count: size), named: "d", for: try url("d"), generation: 0)
        #expect(await cache.scanCount == 2)
    }

    /// 上書きした旧ファイルと削除したファイルのサイズは合計から差し引く。差し引かないと、上限未満でも不要な全ファイルスキャンが走るため。
    @Test func replacedAndRemovedFilesLeaveTheTotal() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let size = 100 * 1_024
        let cache = directories.makeCache(sizeLimit: size * 2 + size / 2)

        _ = try await cache.store(Data(count: size), named: "a", for: try url("a"), generation: 0)
        _ = try await cache.store(Data(count: size), named: "a", for: try url("a"), generation: 0)
        _ = try await cache.store(Data(count: size), named: "b", for: try url("b"), generation: 0)
        await cache.remove(try url("b"))
        _ = try await cache.store(Data(count: size), named: "c", for: try url("c"), generation: 0)

        #expect(await cache.scanCount == 1)
        #expect(await cache.contains(try url("a")))
        #expect(await cache.contains(try url("c")))
    }

    /// サイズ上限を超えるファイルでも、保存直後には削除しない。共有や保存処理に渡す前に消えてしまわないようにするため。
    @Test func keepsMostRecentFileEvenIfOverLimit() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let cache = directories.makeCache(sizeLimit: 1_024)

        _ = try await cache.store(Data(count: 100 * 1_024), named: "big.mp4", for: try url("big"), generation: 0)

        #expect(await cache.contains(try url("big")))
    }

    /// 共有や保存には一時コピーのURLを渡す。キャッシュの元ファイルが整理で削除されても、コピーは読み込める。
    @Test func sharingCopySurvivesRemovalOfCachedFile() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let cache = directories.makeCache()
        let data = Data("photo".utf8)
        _ = try await cache.store(data, named: "a.png", for: try url("a"), generation: 0)

        let copy = try #require(try await cache.copyForSharing(for: try url("a")))
        try FileManager.default.removeItem(at: directories.cache)

        #expect(copy.lastPathComponent == "a.png")
        #expect(copy.path.hasPrefix(directories.sharing.path))
        #expect(try Data(contentsOf: copy) == data)
    }

    /// 共有先の読み込み完了を検知できないため、共有用コピーは次のキャッシュインスタンス生成時（起動時）にまとめて削除する。キャッシュ本体は残す。
    @Test func clearsSharingCopiesOnInit() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let file = try await directories.makeCache().store(Data("photo".utf8), named: "a.png", for: try url("a"), generation: 0)
        let copy = try #require(try await directories.makeCache().copyForSharing(for: try url("a")))

        _ = directories.makeCache()

        #expect(!FileManager.default.fileExists(atPath: copy.path))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// 同じURLのファイルを上書き保存している最中でも、共有用コピーを作成できる。表示用データの再保存と共有操作が競合しても失敗しないようにするため。
    @Test func copyForSharingIsNotBrokenByConcurrentReplacement() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let cache = directories.makeCache()
        let url = try url("a")
        let data = Data(count: 64 * 1_024)
        _ = try await cache.store(data, named: "a.png", for: url, generation: 0)

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for _ in 0..<100 {
                    _ = try await cache.store(data, named: "a.png", for: url, generation: 0)
                }
            }
            group.addTask {
                for _ in 0..<100 {
                    let copy = try #require(try await cache.copyForSharing(for: url))
                    #expect(try Data(contentsOf: copy) == data)
                }
            }
            try await group.waitForAll()
        }
    }

    /// 書き込み途中で中断して残った一時ファイルは、有効なキャッシュとして扱わず整理時に削除する。不完全なファイルを共有しないようにするため。
    @Test func ignoresAndTrimsUnfinishedWrites() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let cache = directories.makeCache(sizeLimit: 1)
        _ = try await cache.store(Data("a".utf8), named: "a.png", for: try url("a"), generation: 0)
        let folder = try #require(try FileManager.default.contentsOfDirectory(at: directories.cache, includingPropertiesForKeys: nil).first)
        try FileManager.default.removeItem(at: folder.appending(path: "a.png"))
        try Data("half".utf8).write(to: folder.appending(path: ".partial-\(UUID().uuidString)"))

        #expect(await cache.contains(try url("a")) == false)
        _ = try await cache.store(Data("b".utf8), named: "b.png", for: try url("b"), generation: 0)

        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    /// ストレージ画面での一覧表示用に、保存済みファイルを最終アクセス順で取得する。一覧取得ではアクセス日時を更新せず、書き込み途中のフォルダは除外する。
    @Test func listsEntriesByLastUse() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let clock = TestClock()
        let cache = directories.makeCache(clock: clock)
        for name in ["a", "b", "c"] {
            _ = try await cache.store(Data(name.utf8), named: "\(name).jpg", for: try url(name), generation: 0)
            clock.advance(by: .seconds(1))
        }
        _ = await cache.file(for: try url("a"))
        try FileManager.default.createDirectory(at: directories.cache.appending(path: "unfinished"), withIntermediateDirectories: true)

        let entries = await cache.entries()

        #expect(entries.map(\.file.lastPathComponent) == ["a.jpg", "c.jpg", "b.jpg"])
        #expect(entries.allSatisfy { $0.size > 0 })
        #expect(await cache.entries() == entries)
    }

    /// 一覧から選択したエントリの共有用コピーを返す。一覧取得後に削除されていた場合はnilを返し、キャッシュディレクトリ外へのアクセスは拒否する。
    @Test func copiesListedEntryForSharing() async throws {
        let directories = Directories()
        defer { directories.remove() }
        let cache = directories.makeCache()
        _ = try await cache.store(Data("photo".utf8), named: "a.jpg", for: try url("a"), generation: 0)
        let entry = try #require(await cache.entries().first)

        let copy = try #require(try await cache.copyForSharing(of: entry.id))

        #expect(copy.lastPathComponent == "a.jpg")
        #expect(try Data(contentsOf: copy) == Data("photo".utf8))
        #expect(try await cache.copyForSharing(of: "..") == nil)
        try await cache.removeCachedFiles()
        #expect(try await cache.copyForSharing(of: entry.id) == nil)
    }
}
