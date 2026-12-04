import Foundation
import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct MediaImageStoreTests {
    private func pngData() throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        return try #require(image.pngData())
    }

    /// 共有や保存で縮小・デコード済みの画像を渡さないよう、元のファイルをバイト列のまま保存する。
    /// URLに拡張子がなかったり実際の形式と異なったりするため、拡張子はデータの中身の形式に合わせる。
    @Test func keepsOriginalFileWithExtensionOfItsFormat() async throws {
        let data = try pngData()
        let files = MediaFileCache.temporary()
        let store = MediaImageStore(files: files) { _, _ in data }
        let url = try #require(URL(string: "https://files.example.social/original/abc.jpg"))

        #expect(await store.hasOriginal(for: url) == false)
        _ = try await store.image(for: url, maxPixelSize: MediaImagePixelSize.full, keepsOriginal: true, purpose: .display)

        #expect(await store.hasOriginal(for: url))
        let file = try #require(await files.file(for: url))
        #expect(file.lastPathComponent == "abc.png")
        #expect(try Data(contentsOf: file) == data)
    }

    /// タイムラインのサムネイルのように元ファイルが不要な読み込みでは、ファイルを保存しない。
    @Test func doesNotKeepOriginalUnlessAsked() async throws {
        let data = try pngData()
        let store = MediaImageStore(files: .temporary()) { _, _ in data }
        let url = try #require(URL(string: "https://files.example.social/small/abc.png"))

        _ = try await store.image(for: url, maxPixelSize: 400, purpose: .display)

        #expect(await store.hasOriginal(for: url) == false)
    }

    /// デコード済み画像がメモリにあっても、元のファイルがキャッシュ整理で消えていたら再読み込みして保存し直す。共有や保存が選べなくなるのを防ぐため。
    @Test func refetchesWhenOriginalWasRemoved() async throws {
        let data = try pngData()
        let files = MediaFileCache.temporary()
        let store = MediaImageStore(files: files) { _, _ in data }
        let url = try #require(URL(string: "https://files.example.social/original/abc.png"))
        _ = try await store.image(for: url, maxPixelSize: MediaImagePixelSize.full, keepsOriginal: true, purpose: .display)
        try FileManager.default.removeItem(at: files.directory)

        _ = try await store.image(for: url, maxPixelSize: MediaImagePixelSize.full, keepsOriginal: true, purpose: .display)

        #expect(await store.hasOriginal(for: url))
    }

    /// ビューアで開く画像は、元のファイルがキャッシュにあれば通信せずにキャッシュから表示する。アプリ再起動後や、メモリキャッシュから追い出された後に開き直すときのため。
    @Test func loadsOriginalFromCacheWithoutFetching() async throws {
        let data = try pngData()
        let files = MediaFileCache.temporary()
        let url = try #require(URL(string: "https://files.example.social/original/abc.png"))
        _ = try await files.store(data, named: "abc.png", for: url, generation: 0)
        let store = MediaImageStore(files: files) { _, _ in throw URLError(.notConnectedToInternet) }

        let image = try await store.image(for: url, maxPixelSize: MediaImagePixelSize.full, keepsOriginal: true, purpose: .display)

        #expect(image.size == CGSize(width: 8, height: 8))
    }

    /// キャッシュされたファイルが破損していてデコードできなければ、再ダウンロードして正しいファイルで置き換える。
    @Test func refetchesWhenCachedOriginalIsBroken() async throws {
        let data = try pngData()
        let files = MediaFileCache.temporary()
        let url = try #require(URL(string: "https://files.example.social/original/abc.png"))
        _ = try await files.store(Data("broken".utf8), named: "abc.png", for: url, generation: 0)
        let store = MediaImageStore(files: files) { _, _ in data }

        _ = try await store.image(for: url, maxPixelSize: MediaImagePixelSize.full, keepsOriginal: true, purpose: .display)

        let file = try #require(await files.file(for: url))
        #expect(try Data(contentsOf: file) == data)
    }

    /// タイムラインのサムネイルのように元ファイルを残さない読み込みは、キャッシュを参照せずに通信する。ファイルキャッシュはビューアで開いた元画像のためのもの。
    @Test func thumbnailsDoNotReadCache() async throws {
        let data = try pngData()
        let files = MediaFileCache.temporary()
        let url = try #require(URL(string: "https://files.example.social/original/abc.png"))
        _ = try await files.store(data, named: "abc.png", for: url, generation: 0)
        let fetched = Mutex(0)
        let store = MediaImageStore(files: files) { _, _ in
            fetched.withLock { $0 += 1 }
            return data
        }

        _ = try await store.image(for: url, maxPixelSize: 400, purpose: .display)

        #expect(fetched.withLock { $0 } == 1)
    }

    /// 動画の先頭から最初のフレームを作れなければ、サーバーのプレビューを出し、その動画は先頭を再読み込みしない。
    @Test func videoFrameFallsBackToPreviewAndIsNotRetried() async throws {
        let png = try pngData()
        let rangeReads = Mutex(0)
        let store = MediaImageStore(files: .temporary()) { _, range in
            guard range != nil else { return png }
            rangeReads.withLock { $0 += 1 }
            return Data("not a video".utf8)
        }
        let video = try #require(URL(string: "https://files.example.social/original/abc.mp4"))
        let preview = try #require(URL(string: "https://files.example.social/small/abc.png"))
        let request = MediaThumbnailRequest(url: video, maxPixelSize: 1_024, source: .videoFrame(fallback: preview), purpose: .display)

        let image = try await store.thumbnail(for: request)
        _ = try await store.thumbnail(for: request)

        #expect(image.size == CGSize(width: 8, height: 8))
        #expect(rangeReads.withLock { $0 } == 1)
        #expect(store.cachedThumbnail(for: request) != nil)
    }

    /// 通信エラー時は、プレビューを表示しても接続回復後に生成できるため、バックオフ間隔をおいて再試行する。間隔経過前の再描画では、再試行せずプレビューを返す。
    @Test func videoFrameIsRetriedAfterNetworkFailure() async throws {
        let png = try pngData()
        let rangeReads = Mutex(0)
        let clock = TestClock()
        let store = MediaImageStore(files: .temporary(), clock: clock, retryPolicy: { RetrySchedule.Policy(initialDelay: .seconds(5), maxDelay: .seconds(60)) }) { _, range in
            guard range != nil else { return png }
            rangeReads.withLock { $0 += 1 }
            throw URLError(.notConnectedToInternet)
        }
        let video = try #require(URL(string: "https://files.example.social/original/abc.mp4"))
        let preview = try #require(URL(string: "https://files.example.social/small/abc.png"))
        let request = MediaThumbnailRequest(url: video, maxPixelSize: 1_024, source: .videoFrame(fallback: preview), purpose: .display)

        _ = try await store.thumbnail(for: request)
        _ = try await store.thumbnail(for: request)
        #expect(rangeReads.withLock { $0 } == 1)

        clock.advance(by: .seconds(5))
        _ = try await store.thumbnail(for: request)
        #expect(rangeReads.withLock { $0 } == 2)
        #expect(store.cachedThumbnail(for: request) == nil)
    }

    /// サーバー混雑時の429や5xxエラーは待てば生成できるため、プレビューを表示したうえで間隔をおいて再試行する。起動中ずっとプレビューのままにしない。
    @Test(arguments: [429, 503])
    func videoFrameIsRetriedAfterTemporaryStatus(statusCode: Int) async throws {
        let png = try pngData()
        let rangeReads = Mutex(0)
        let clock = TestClock()
        let store = MediaImageStore(files: .temporary(), clock: clock, retryPolicy: { RetrySchedule.Policy(initialDelay: .seconds(5), maxDelay: .seconds(60)) }) { _, range in
            guard range != nil else { return png }
            rangeReads.withLock { $0 += 1 }
            throw HTTPStatusError(statusCode: statusCode)
        }
        let video = try #require(URL(string: "https://files.example.social/original/abc.mp4"))
        let preview = try #require(URL(string: "https://files.example.social/small/abc.png"))
        let request = MediaThumbnailRequest(url: video, maxPixelSize: 1_024, source: .videoFrame(fallback: preview), purpose: .display)

        _ = try await store.thumbnail(for: request)
        #expect(rangeReads.withLock { $0 } == 1)

        clock.advance(by: .seconds(5))
        _ = try await store.thumbnail(for: request)
        #expect(rangeReads.withLock { $0 } == 2, "一時的な失敗のあとに作り直しませんでした")
    }

    /// タイムライン描画用の読み込みは自動通信（`.display`）として送信し、制限中は送信しない。ビューアで開くときはユーザー操作（`.action`）として送信する。
    @Test func loadsAreSentWithTheirOrigin() async throws {
        let png = try pngData()
        let origins = Mutex<[RequestPurpose?]>([])
        let store = MediaImageStore(files: .temporary()) { _, _ in
            origins.withLock { $0.append(RequestPurpose.current) }
            return png
        }

        _ = try await store.image(for: try #require(URL(string: "https://files.example.social/1.png")), maxPixelSize: 8, purpose: .display)
        _ = try await store.image(for: try #require(URL(string: "https://files.example.social/2.png")), maxPixelSize: 8, keepsOriginal: true, retriesNow: true, purpose: .action)

        #expect(origins.withLock { $0 } == [.display, .action])
    }

    /// プリフェッチは、デコードせずにプリフェッチ用キャッシュへ保存し、メディアキャッシュには置かない。プリフェッチ用途（`.prefetch`）として送信する。
    @Test func prefetchStoresOriginalInPrefetchCacheOnly() async throws {
        let png = try pngData()
        let files = MediaFileCache.temporary()
        let prefetched = MediaFileCache.temporary()
        let purposes = Mutex<[RequestPurpose?]>([])
        let store = MediaImageStore(files: files, prefetchedFiles: prefetched) { _, _ in
            purposes.withLock { $0.append(RequestPurpose.current) }
            return png
        }
        let url = try #require(URL(string: "https://files.example.social/original/1.png"))

        await store.prefetchOriginal(url, purpose: .prefetch)

        #expect(await prefetched.contains(url))
        #expect(await files.contains(url) == false)
        #expect(store.cachedImage(for: url, maxPixelSize: MediaImagePixelSize.full) == nil)
        #expect(purposes.withLock { $0 } == [.prefetch])

        // すでにキャッシュにあれば、再読み込みしない。
        await store.prefetchOriginal(url, purpose: .prefetch)
        #expect(purposes.withLock { $0 }.count == 1)
    }

    /// ビューアで開いたら、プリフェッチ済みファイルを通信せずに使い、メディアキャッシュへ移動する。
    @Test func viewerUsesPrefetchedOriginalAndMovesItToMediaCache() async throws {
        let png = try pngData()
        let files = MediaFileCache.temporary()
        let prefetched = MediaFileCache.temporary()
        let fetches = Mutex(0)
        let store = MediaImageStore(files: files, prefetchedFiles: prefetched) { _, _ in
            fetches.withLock { $0 += 1 }
            return png
        }
        let url = try #require(URL(string: "https://files.example.social/original/1.png"))
        await store.prefetchOriginal(url, purpose: .prefetch)

        _ = try await store.image(for: url, maxPixelSize: MediaImagePixelSize.full, keepsOriginal: true, retriesNow: true, purpose: .action)

        #expect(fetches.withLock { $0 } == 1)
        #expect(await files.contains(url))
        #expect(await prefetched.contains(url) == false)
        #expect(await store.hasOriginal(for: url))
    }

    /// サムネイル用に元画像を読み込んだら、プリフェッチ用キャッシュにも共有し、プリフェッチで同じファイルを再読み込みしない。
    @Test func thumbnailOriginalIsSharedWithPrefetch() async throws {
        let png = try pngData()
        let prefetched = MediaFileCache.temporary()
        let fetches = Mutex(0)
        let store = MediaImageStore(files: .temporary(), prefetchedFiles: prefetched) { _, _ in
            fetches.withLock { $0 += 1 }
            return png
        }
        let url = try #require(URL(string: "https://files.example.social/original/1.png"))

        _ = try await store.image(for: url, maxPixelSize: 1_024, purpose: .enhancement(onExpensiveNetwork: true), sharesWithPrefetch: true)
        await store.prefetchOriginal(url, purpose: .prefetch)

        #expect(fetches.withLock { $0 } == 1)
        #expect(await prefetched.contains(url))
    }

    /// サムネイルとして読み込み中なら、プリフェッチはその完了を待ち、重複してリクエストしない。
    @Test func prefetchWaitsForThumbnailOriginalInFlight() async throws {
        let png = try pngData()
        let gate = Gate()
        let fetches = Mutex(0)
        let store = MediaImageStore(files: .temporary(), prefetchedFiles: .temporary()) { _, _ in
            fetches.withLock { $0 += 1 }
            try await gate.wait()
            return png
        }
        let url = try #require(URL(string: "https://files.example.social/original/1.png"))
        let thumbnail = Task { try await store.image(for: url, maxPixelSize: 1_024, purpose: .enhancement(onExpensiveNetwork: true), sharesWithPrefetch: true) }
        try await waitUntil { gate.waiterCount == 1 }

        let prefetch = Task { await store.prefetchOriginal(url, purpose: .prefetch) }
        gate.open()
        _ = try await thumbnail.value
        await prefetch.value

        #expect(fetches.withLock { $0 } == 1)
    }

    /// ぼかし表示中にプリフェッチしているサムネイルは、ぼかし解除後の表示用読み込みがその完了を待ち、同じ画像を再読み込みしない。
    @Test func revealJoinsCoveredPrefetchInFlight() async throws {
        let png = try pngData()
        let gate = Gate()
        let fetches = Mutex(0)
        let store = MediaImageStore(files: .temporary()) { _, _ in
            fetches.withLock { $0 += 1 }
            try await gate.wait()
            return png
        }
        let url = try #require(URL(string: "https://files.example.social/small/1.png"))
        let prefetch = MediaThumbnailRequest(url: url, maxPixelSize: 512, purpose: .display).sent(as: .prefetch)
        let covered = Task { try await store.thumbnail(for: prefetch) }
        try await waitUntil { gate.waiterCount == 1 }

        let revealed = Task { try await store.thumbnail(for: MediaThumbnailRequest(url: url, maxPixelSize: 512, purpose: .display)) }
        gate.open()
        _ = try await covered.value
        _ = try await revealed.value

        #expect(fetches.withLock { $0 } == 1)
        #expect(store.cachedThumbnail(for: MediaThumbnailRequest(url: url, maxPixelSize: 512, purpose: .display)) != nil)
    }

    /// ぼかし表示の動画で最初のフレームを生成できなかったら、代替のプレビュー画像もプリフェッチ用途で読み込む。モバイル通信に切り替わってOSが拒否しても、表示用途に格上げして読み込まない。
    @Test func coveredVideoFallbackKeepsPrefetchPurpose() async throws {
        let png = try pngData()
        let purposes = Mutex<[RequestPurpose?]>([])
        let store = MediaImageStore(files: .temporary()) { _, range in
            purposes.withLock { $0.append(RequestPurpose.current) }
            if range != nil {
                throw URLError(.notConnectedToInternet, userInfo: [NSURLErrorNetworkUnavailableReasonKey: URLError.NetworkUnavailableReason.expensive.rawValue])
            }
            return png
        }
        let video = try #require(URL(string: "https://files.example.social/original/1.mp4"))
        let preview = try #require(URL(string: "https://files.example.social/small/1.png"))
        let request = MediaThumbnailRequest(url: video, maxPixelSize: 1_024, source: .videoFrame(fallback: preview), purpose: .display, isOriginal: true).sent(as: .prefetch)

        _ = try await store.thumbnail(for: request)

        #expect(purposes.withLock { $0 } == [.prefetch, .prefetch])
    }

    /// ぼかし解除で表示しようとする呼び出しが複数あり、待機していたプリフェッチがOSに拒否されたら、再読み込みは1回だけ行う。
    @Test func refusedPrefetchIsReadAgainOnceForManyRevealers() async throws {
        let png = try pngData()
        let gate = Gate()
        let fetches = Mutex(0)
        let store = MediaImageStore(files: .temporary()) { _, _ in
            fetches.withLock { $0 += 1 }
            guard RequestPurpose.current == .prefetch else { return png }
            try await gate.wait()
            throw URLError(.notConnectedToInternet, userInfo: [NSURLErrorNetworkUnavailableReasonKey: URLError.NetworkUnavailableReason.expensive.rawValue])
        }
        let url = try #require(URL(string: "https://files.example.social/small/2.png"))
        let covered = Task { try await store.image(for: url, maxPixelSize: 512, purpose: .prefetch) }
        try await waitUntil { gate.waiterCount == 1 }
        var entered = 0
        let reveals = (0..<3).map { _ in
            Task { @MainActor in
                entered += 1
                return try await store.image(for: url, maxPixelSize: 512, purpose: .display)
            }
        }
        try await waitUntil { entered == 3 }

        gate.open()
        _ = await covered.result
        for reveal in reveals {
            _ = try await reveal.value
        }

        #expect(fetches.withLock { $0 } == 2)
    }

    /// ぼかし表示中のプリフェッチでも、過去に読み込み失敗した画像はスキップする。
    @Test func coveredPrefetchSkipsImagesThatFailed() async throws {
        let clock = TestClock()
        let fetches = Mutex(0)
        let store = MediaImageStore(files: .temporary(), clock: clock) { _, _ in
            fetches.withLock { $0 += 1 }
            throw HTTPStatusError(statusCode: 503)
        }
        let url = try #require(URL(string: "https://files.example.social/small/3.png"))
        let request = MediaThumbnailRequest(url: url, maxPixelSize: 512, purpose: .display).sent(as: .prefetch)
        _ = try? await store.thumbnail(for: request)
        clock.advance(by: .seconds(600))

        await #expect(throws: ImageLoadDeferred.self) { try await store.thumbnail(for: request) }
        #expect(fetches.withLock { $0 } == 1)
    }

    /// 読み込み失敗した画像は、リトライ間隔が過ぎるまでプリフェッチしない。
    @Test func prefetchSkipsImagesThatFailed() async throws {
        let fetches = Mutex(0)
        let prefetched = MediaFileCache.temporary()
        let store = MediaImageStore(files: .temporary(), prefetchedFiles: prefetched) { _, _ in
            fetches.withLock { $0 += 1 }
            throw HTTPStatusError(statusCode: 503)
        }
        let url = try #require(URL(string: "https://files.example.social/original/1.png"))

        await store.prefetchOriginal(url, purpose: .prefetch)
        await store.prefetchOriginal(url, purpose: .prefetch)

        #expect(fetches.withLock { $0 } == 1)
        #expect(await prefetched.contains(url) == false)
    }

    /// Wi-Fiで開始した元画像の読み込みがモバイル通信への切り替えでOSに拒否されても、同じURLをプレビューとして読み込む処理はその失敗を引き継がずに読み込む。
    @Test func displayLoadDoesNotJoinEnhancementRefusedOnNetwork() async throws {
        let png = try pngData()
        let enhancementStarted = Gate()
        let refuse = Gate()
        let store = MediaImageStore(files: .temporary()) { _, _ in
            guard RequestPurpose.current == .enhancement(onExpensiveNetwork: false) else { return png }
            enhancementStarted.open()
            try await refuse.wait()
            throw URLError(.notConnectedToInternet, userInfo: [NSURLErrorNetworkUnavailableReasonKey: URLError.NetworkUnavailableReason.expensive.rawValue])
        }
        let url = try #require(URL(string: "https://files.example.social/1.png"))

        let enhancement = Task { try await store.image(for: url, maxPixelSize: 8, purpose: .enhancement(onExpensiveNetwork: false)) }
        try await enhancementStarted.wait()
        let display = Task { try await store.image(for: url, maxPixelSize: 8, purpose: .display) }
        refuse.open()

        await #expect(throws: URLError.self) { try await enhancement.value }
        _ = try await display.value
    }

    /// バックグラウンドに移行しても、読み込み済み画像を破棄しない（docs/image-loading.mdの「メモリに持つ画像」）。
    @Test func imagesSurviveEnteringTheBackground() async throws {
        let data = try pngData()
        let store = MediaImageStore(files: .temporary()) { _, _ in data }
        let urls = try (0..<3).map { try #require(URL(string: "https://files.example.social/small/\($0).png")) }
        for url in urls {
            _ = try await store.image(for: url, maxPixelSize: 8, purpose: .display)
        }

        whileInBackground {
            for url in urls {
                #expect(store.cachedImage(for: url, maxPixelSize: 8) != nil, "バックグラウンドに移行したときに画像を捨てました")
            }
        }
    }

    /// メモリ警告で解放するのは未使用の画像のみ。表示中の画像は解放後も同じインスタンスを返す。
    @Test func releasingUnusedMemoryKeepsShownImages() async throws {
        let data = try pngData()
        let store = MediaImageStore(files: .temporary()) { _, _ in data }
        let shownURL = try #require(URL(string: "https://files.example.social/small/shown.png"))
        let unusedURL = try #require(URL(string: "https://files.example.social/small/unused.png"))
        let shown = try await store.image(for: shownURL, maxPixelSize: 8, purpose: .display)
        _ = try await store.image(for: unusedURL, maxPixelSize: 8, purpose: .display)

        store.releaseUnusedMemory()

        #expect(store.cachedImage(for: shownURL, maxPixelSize: 8) === shown)
        #expect(store.cachedImage(for: unusedURL, maxPixelSize: 8) == nil)
    }
}

/// 読み込みに失敗した画像は、タイムライン描画時はバックオフ間隔をおいて再読み込みし、ビューアを開いたときは即座に再読み込みする。
@Suite(.scratch, .failureState)
@MainActor
struct MediaImageStoreRetryTests {
    private let clock = TestClock()
    private let url = URL(filePath: "/").appending(path: "small.png")

    @Test func failedImageIsRetriedAfterTheDelayOrWhenTheUserOpensIt() async throws {
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }.pngData())
        let reads = Mutex(0)
        let store = MediaImageStore(files: .temporary(), clock: clock, retryPolicy: { RetrySchedule.Policy(initialDelay: .seconds(5), maxDelay: .seconds(60)) }) { _, _ in
            let read = reads.withLock { reads in
                defer { reads += 1 }
                return reads
            }
            if read < 2 { throw HTTPStatusError(statusCode: 503) }
            return png
        }

        await #expect(throws: HTTPStatusError.self) { try await store.image(for: url, maxPixelSize: 8, purpose: .display) }
        await #expect(throws: ImageLoadDeferred.self) { try await store.image(for: url, maxPixelSize: 8, purpose: .display) }
        #expect(reads.withLock { $0 } == 1)

        clock.advance(by: .seconds(5))
        await #expect(throws: HTTPStatusError.self) { try await store.image(for: url, maxPixelSize: 8, purpose: .display) }
        #expect(reads.withLock { $0 } == 2)

        _ = try await store.image(for: url, maxPixelSize: 8, retriesNow: true, purpose: .action)
        #expect(reads.withLock { $0 } == 3)
    }
}
