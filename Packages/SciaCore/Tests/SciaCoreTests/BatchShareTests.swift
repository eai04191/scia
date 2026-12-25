import Foundation
@testable import SciaCore
import SciaTesting
import Synchronization
import Testing

/// まとめて共有するメディアを用意する間に、次を始めたり止めたりしたとき。仕様はdocs/batch-actions.mdの「共有」にある。
@MainActor
@Suite(.scratch)
struct BatchShareTests {
    private struct Failure: Error {}

    /// 開くまでファイルを返さない取得元。渡された進捗の受け取り口を、返したあとも持ち続ける。
    @MainActor
    private final class Source {
        private(set) var fetched: [String] = []
        private(set) var reports: [String: @MainActor (Double) -> Void] = [:]
        var gates: [String: Gate] = [:]
        var refused: Set<String> = []

        func fetch(_ url: URL, onProgress: @escaping @MainActor (Double) -> Void) async throws -> URL {
            let name = url.lastPathComponent
            fetched.append(name)
            reports[name] = onProgress
            // 止めたあとに応答が届く場合を確かめるため、取り消されても門が開くまで待つ。
            await Task { [gate = gates[name]] in try? await gate?.wait() }.value
            guard !refused.contains(name) else { throw Failure() }
            return URL(fileURLWithPath: "/tmp/\(name)")
        }
    }

    @MainActor
    private final class Opened {
        let source = Source()
        let tasks = TaskScope()
        private(set) var shown: [BatchShare.Progress?] = []
        private(set) var finished: [BatchShare.Outcome] = []

        private(set) lazy var share = {
            let share = BatchShare(tasks: tasks) { [source] in try await source.fetch($0, onProgress: $1) }
            share.onProgressChange = { [unowned self] in shown.append($0) }
            share.onFinish = { [unowned self] in
                #expect(share.progress == nil, "終わったことを伝える前に、進捗を消していません")
                finished.append($0)
            }
            return share
        }()

        var items: [BatchShare.Items] {
            finished.compactMap { if case .ready(let items) = $0 { items } else { nil } }
        }

        var files: [[String]] { items.map { $0.files.map(\.lastPathComponent) } }
    }

    private func status(_ id: String, media: String...) -> Status {
        Status(
            id: id,
            createdAt: Date(timeIntervalSince1970: 0),
            account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil),
            content: "<p>本文\(id)</p>",
            spoilerText: "",
            url: nil,
            mediaAttachments: media.map { MediaAttachment(id: $0, type: .image, url: URL(string: "https://files.example/\($0)"), previewUrl: nil) }
        )
    }

    /// 選んだ順の本文とファイルを渡し、進捗は用意し終えたら消す。
    @Test func deliversTextAndFilesInOrder() async throws {
        let opened = Opened()

        opened.share.start([status("1", media: "a", "b"), status("2", media: "c")])
        try await waitUntil { opened.finished.count >= 1 }

        #expect(opened.files == [["a", "b", "c"]])
        #expect(opened.items.first?.text == "本文1\n\n本文2")
        #expect(opened.shown.first == .some(.init(completed: 0, total: 3, fraction: nil)))
        #expect(opened.shown.suffix(2) == [.init(completed: 3, total: 3, fraction: 1), nil])
    }

    /// メディアのない投稿だけなら、ダウンロードせずにすぐ渡す。
    @Test func deliversTextWithoutDownload() {
        let opened = Opened()

        opened.share.start([status("1")])

        #expect(opened.items == [.init(text: "本文1", files: [])])
        #expect(opened.shown.isEmpty)
    }

    enum Ending: CaseIterable, Sendable {
        case next, stop
    }

    /// ダウンロードの途中で次を始めるか止めたら、前の分は進捗も結果も伝えない。
    @Test(arguments: Ending.allCases)
    func replacedOrStoppedShareStaysSilent(ending: Ending) async throws {
        let opened = Opened()
        let (first, second) = (Gate(), Gate())
        opened.source.gates = ["a": first, "b": second]
        opened.share.start([status("1", media: "a")])
        try await waitUntil { first.waiterCount >= 1 }

        switch ending {
        case .next:
            opened.share.start([status("2", media: "b")])
            try await waitUntil { second.waiterCount >= 1 }
        case .stop:
            opened.share.stop()
        }
        let expected: BatchShare.Progress? = ending == .next ? .init(completed: 0, total: 1, fraction: nil) : nil
        #expect(opened.share.progress == expected)
        opened.source.reports["a"]?(0.5)
        first.open()
        if ending == .stop { await opened.tasks.waitForRunning() }
        #expect(opened.share.progress == expected)
        #expect(opened.finished.isEmpty)

        second.open()
        await opened.tasks.waitForRunning()
        #expect(opened.files == (ending == .next ? [["b"]] : []))
        #expect(opened.share.progress == nil)
    }

    /// ダウンロードできないメディアがあれば、残りを読まずに理由を伝える。
    @Test func failureIsDelivered() async throws {
        let opened = Opened()
        opened.source.refused = ["b"]

        opened.share.start([status("1", media: "a", "b", "c")])
        try await waitUntil { opened.finished.count >= 1 }

        guard case .failed(let error) = try #require(opened.finished.first) else {
            Issue.record("ダウンロードできなかったのに、失敗を伝えていません")
            return
        }
        #expect(error is Failure)
        #expect(opened.source.fetched == ["a", "b"])
        #expect(opened.share.progress == nil)
    }

    /// ダウンロードを待つ間に、置いてあるファイルを消す操作。
    enum Removal: CaseIterable, Sendable {
        /// 設定のストレージで、キャッシュを消す。
        case storage
        /// ほかのアカウントからログアウトする。
        case logout
    }

    /// ダウンロードの途中でキャッシュを消したら、残りを読まずに、失敗ではなく中止したことを伝える。
    @Test(arguments: Removal.allCases)
    func removingCacheWhileDownloadingStopsShare(removal: Removal) async throws {
        let directory = TestScratch.url("BatchShareTests")
        let files = MediaFileCache(directory: directory.appending(path: "cache"), sharingDirectory: directory.appending(path: "sharing"))
        let gate = Gate()
        let downloaded = Mutex<[String]>([])
        let downloads = MediaDownloads(files: files, stagingDirectory: directory.appending(path: "staging"), localImageDirectory: nil) { url, folder, _ in
            downloaded.withLock { $0.append(url.lastPathComponent) }
            try await gate.wait()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: url.lastPathComponent)
            try Data("image".utf8).write(to: file)
            return file
        }
        let share = BatchShare(tasks: TaskScope(), fetch: downloads.fileForSharing)
        var finished: [BatchShare.Outcome] = []
        share.onFinish = { finished.append($0) }

        share.start([status("1", media: "a", "b")])
        try await waitUntil { gate.waiterCount >= 1 }
        switch removal {
        case .storage: try await files.removeCachedFiles()
        case .logout: await files.removeAll()
        }
        gate.open()
        try await waitUntil { finished.count >= 1 }

        guard case .stopped = try #require(finished.first) else {
            Issue.record("中止したことを伝えていません")
            return
        }
        #expect(downloaded.withLock { $0 } == ["a"])
        #expect(share.progress == nil)
    }

    /// 終わったあとに届いた進捗で、消した進捗が戻らない。
    @Test func lateProgressIsIgnored() async throws {
        let opened = Opened()
        opened.share.start([status("1", media: "a")])
        try await waitUntil { opened.finished.count >= 1 }

        opened.source.reports["a"]?(0.9)

        #expect(opened.share.progress == nil)
    }
}
