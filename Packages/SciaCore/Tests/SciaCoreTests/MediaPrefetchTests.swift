import Foundation
import SciaTesting
import Testing
@testable import SciaCore

@MainActor
struct MediaPrefetchTests {
    private func attachment(_ id: String, _ type: MediaAttachment.Kind, url: String?, remoteUrl: String? = nil) -> MediaAttachment {
        MediaAttachment(id: id, type: type, url: url.flatMap(URL.init(string:)), previewUrl: URL(string: "https://example.social/small/\(id).png"), remoteUrl: remoteUrl.flatMap(URL.init(string:)))
    }

    /// ビューアと同様にオリジナル画像を取得する。自サーバーにキャッシュがない画像は、設定の「投稿元から自動で読み込む」がオンの場合のみリモートサーバーのオリジナル画像を取得する。画像以外のメディア種別はプリフェッチしない。
    @Test(arguments: [true, false])
    func readsViewerImagesOnly(asksOrigin: Bool) {
        let items = MediaPrefetch.items(of: [
            attachment("1", .image, url: "https://example.social/original/1.png"),
            attachment("2", .video, url: "https://example.social/original/2.mp4"),
            attachment("3", .gifv, url: "https://example.social/original/3.mp4"),
            attachment("4", .image, url: nil, remoteUrl: "https://remote.example/4.png"),
            attachment("5", .image, url: "https://example.social/original/1.png"),
        ], memory: UnfetchedMediaMemory(), asksOrigin: asksOrigin)
        let expected = ["https://example.social/original/1.png"] + (asksOrigin ? ["https://remote.example/4.png"] : [])
        #expect(items.map(\.url.absoluteString) == expected)
    }

    /// 自サーバーにない添付ファイルは、記録済みの参照先が画像であれば、ビューアと同じ読み込み上限サイズで取得する。
    @Test func readsRememberedUnfetchedImage() {
        let unfetched = attachment("6", .unknown("unknown"), url: "https://example.social/media_proxy/6/original", remoteUrl: "https://remote.example/6.png")
        let memory = UnfetchedMediaMemory()
        let head = MediaFileHead(url: URL(string: "https://remote.example/6.png")!, kind: .image, byteCount: 800)
        memory.remember(UnfetchedMediaFile(head: head, source: .origin, readLimit: 1_000), for: unfetched)
        #expect(MediaPrefetch.items(of: [unfetched], memory: memory, asksOrigin: true) == [MediaPrefetch.Item(url: head.url, readLimit: 1_000)])
        #expect(MediaPrefetch.items(of: [unfetched], memory: memory, asksOrigin: false).isEmpty)
    }

    /// 同時実行数は1つに制限し、前の読み込みが完了してから次を開始する。
    @Test func loadsOneAtATimeInOrder() async throws {
        let gates = ["a": Gate(), "b": Gate()]
        var started: [String] = []
        let queue = PrefetchQueue<String>(scope: TaskScope(), purpose: .prefetch) { item in
            started.append(item)
            try? await gates[item]?.wait()
        }
        queue.replace(with: ["a", "b"])
        try await waitUntil { gates["a"]?.waiterCount == 1 }
        #expect(started == ["a"])

        gates["a"]?.open()
        try await waitUntil { gates["b"]?.waiterCount == 1 }
        #expect(started == ["a", "b"])
        gates["b"]?.open()
        try await waitUntil { !queue.isLoading }
    }

    /// 新しいキューから外れた項目はキャンセルし、新しい項目を先頭から読み込む。現在読み込み中の項目が新しいキューにも含まれている場合は、キャンセルせず完了させる。
    @Test func replacingStopsItemsThatLeftAndKeepsTheCurrentOne() async throws {
        let gate = Gate()
        var started: [String] = []
        var cancelled: [String] = []
        let queue = PrefetchQueue<String>(scope: TaskScope(), purpose: .prefetch) { item in
            started.append(item)
            do {
                try await gate.wait()
            } catch {
                cancelled.append(item)
            }
        }
        queue.replace(with: ["a", "b"])
        try await waitUntil { gate.waiterCount == 1 }

        queue.replace(with: ["c", "a"])
        #expect(cancelled.isEmpty)
        queue.replace(with: ["c"])
        try await waitUntil { cancelled == ["a"] && started == ["a", "c"] && gate.waiterCount == 1 }

        gate.open()
        try await waitUntil { !queue.isLoading }
        #expect(started == ["a", "c"])
    }

    /// キューを空にしたら読み込み中のタスクもキャンセルし、待機中の項目をすべて破棄する。
    @Test func clearingStopsEverything() async throws {
        let gate = Gate()
        var cancelled = false
        let queue = PrefetchQueue<String>(scope: TaskScope(), purpose: .prefetch) { _ in
            do {
                try await gate.wait()
            } catch {
                cancelled = true
            }
        }
        queue.replace(with: ["a", "b"])
        try await waitUntil { gate.waiterCount == 1 }

        queue.replace(with: [])
        #expect(!queue.isLoading)
        try await waitUntil { cancelled }
        #expect(gate.waiterCount == 0)
    }

    /// スコープ（所有者）を閉じたら読み込み中のタスクをキャンセルし、残りの項目も実行しない。ログアウト済みアカウントの画像を読み込まないようにするため。
    @Test func closingTheScopeStopsTheRest() async throws {
        let scope = TaskScope()
        let gate = Gate()
        var started: [String] = []
        let queue = PrefetchQueue<String>(scope: scope, purpose: .prefetch) { item in
            started.append(item)
            try? await gate.wait()
        }
        queue.replace(with: ["a", "b"])
        try await waitUntil { gate.waiterCount == 1 }

        scope.close()
        try await waitUntil { scope.runningCount == 0 }
        #expect(started == ["a"])
        #expect(!queue.isLoading)
        queue.replace(with: ["c"])
        #expect(!queue.isLoading)
        #expect(scope.runningCount == 0)
    }
}
