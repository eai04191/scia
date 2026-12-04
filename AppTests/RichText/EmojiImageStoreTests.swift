import Foundation
import ImageIO
import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Scia

/// 読めなかった絵文字は、起動し直すまで文字のままにせず、間隔をおいて再読み込みする。
@MainActor
@Suite(.failureState)
struct EmojiImageStoreTests {
    private let clock = TestClock()
    private let url = URL(filePath: "/").appending(path: "emoji.png")

    /// 1回目は`first`で失敗し、2回目からは画像を返す。読んだ回数を数える。
    private final class Responses: Sendable {
        private let count = Mutex(0)
        let first: any Error & Sendable

        init(first: any Error & Sendable) {
            self.first = first
        }

        var fetchCount: Int { count.withLock { $0 } }

        func fetch(_: URL) throws -> Data {
            let isFirst = count.withLock { count in
                defer { count += 1 }
                return count == 0
            }
            if isFirst { throw first }
            return try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }.pngData())
        }
    }

    private func makeStore(_ responses: Responses) -> EmojiImageStore<UIImage> {
        EmojiImageStore(clock: clock, retryPolicy: { RetrySchedule.Policy(initialDelay: .seconds(5), maxDelay: .seconds(60)) }) { url in
            try responses.fetch(url)
        }
    }

    /// 通信の失敗やサーバーの一時的な障害で読めなかった絵文字は、間隔が過ぎてから描くと再読み込みし、読めたら画像で描く。
    /// 再読み込みしている間も、文字で描き続ける。
    @Test(arguments: [URLError(.notConnectedToInternet) as any Error & Sendable, HTTPStatusError(statusCode: 503)])
    func temporaryFailureIsRetriedAfterTheDelay(error: any Error & Sendable) async throws {
        let responses = Responses(first: error)
        let store = makeStore(responses)

        #expect(store.image(for: url) == nil)
        try await waitUntil { store.hasFailed(url) }
        #expect(store.image(for: url) == nil)
        #expect(responses.fetchCount == 1, "間隔の前に再読み込みしました")

        clock.advance(by: .seconds(5))
        #expect(store.image(for: url) == nil)
        #expect(store.hasFailed(url), "再読み込みしている間に文字で描かなくなりました")
        try await waitUntil { store.image(for: url) != nil }
        #expect(responses.fetchCount == 2)
        #expect(!store.hasFailed(url))
    }

    /// 消えた画像は、自動では再読み込みしない。使う人がメニューを開いたときは再読み込みする。
    @Test func missingImageIsRetriedOnlyWhenTheUserAsks() async throws {
        let responses = Responses(first: HTTPStatusError(statusCode: 404))
        let store = makeStore(responses)

        _ = store.image(for: url)
        try await waitUntil { store.hasFailed(url) }
        clock.advance(by: .seconds(3600))
        #expect(store.image(for: url) == nil)
        #expect(responses.fetchCount == 1)

        _ = store.image(for: url, retriesNow: true)
        try await waitUntil { store.image(for: url) != nil }
        #expect(responses.fetchCount == 2)
    }

    /// 静止画は行の高さに合わせて描画するため、横長でも高さを96pxにそろえて縮小する。
    @Test(arguments: [(400, 100, 384, 96), (100, 400, 24, 96), (40, 20, 40, 20)])
    func stillImageIsShrunkToTheRowHeight(width: Int, height: Int, expectedWidth: Int, expectedHeight: Int) async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }.pngData())
        let store = EmojiImageStore(clock: clock) { _ in png }

        _ = store.image(for: url)
        try await waitUntil { store.image(for: url) != nil }
        let image = try #require(store.image(for: url)?.cgImage)
        #expect(image.width == expectedWidth)
        #expect(image.height == expectedHeight)
    }

    /// 同じサーバーの`/media_proxy`が429で止められている間は、まだ読んでいない絵文字も読まない。
    @Test func freshEmojiWaitsWhileTheProxyIsRateLimited() async throws {
        let limited = try #require(URL(string: "https://example.social/media_proxy/1/original"))
        let fresh = try #require(URL(string: "https://example.social/media_proxy/2/original"))
        let reads = Mutex<[URL]>([])
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }.pngData())
        let store = EmojiImageStore(clock: clock, retryPolicy: { RetrySchedule.Policy(initialDelay: .seconds(5), maxDelay: .seconds(60)) }) { url in
            reads.withLock { $0.append(url) }
            if url == limited { throw HTTPStatusError(statusCode: 429, retryAfter: .seconds(120)) }
            return png
        }

        _ = store.image(for: limited)
        try await waitUntil { store.hasFailed(limited) }
        #expect(store.image(for: fresh) == nil)
        #expect(reads.withLock { $0 } == [limited])

        clock.advance(by: .seconds(120))
        _ = store.image(for: fresh)
        try await waitUntil { store.image(for: fresh) != nil }
        #expect(reads.withLock { $0 } == [limited, fresh])
    }

    /// 表示時の読み込みは自動リクエストとして送り、レート制限中は送らない。ユーザーが開いた操作はユーザー操作のリクエストとして送る。
    @Test func loadsAreSentWithTheirOrigin() async throws {
        let origins = Mutex<[RequestPurpose?]>([])
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }.pngData())
        let store = EmojiImageStore(clock: clock, retryPolicy: { RetrySchedule.Policy(initialDelay: .seconds(5), maxDelay: .seconds(60)) }) { _ in
            origins.withLock { $0.append(RequestPurpose.current) }
            return png
        }

        _ = store.image(for: url)
        try await waitUntil { origins.withLock { $0.count } == 1 }
        _ = store.image(for: URL(filePath: "/").appending(path: "other.png"), retriesNow: true)
        try await waitUntil { origins.withLock { $0.count } == 2 }

        #expect(origins.withLock { $0 } == [.display, .action])
    }

    /// バックグラウンドに移行しても読み込んだ静止画を破棄しない。破棄すると、行を再描画するたびに画面に出ている絵文字を空けた場所で描画して再読み込みするため。
    /// Macではウィンドウが見えたまま録画ツールなどにフォーカスが移ってもバックグラウンド状態の扱いになる。
    @Test func stillImagesSurviveEnteringTheBackground() async throws {
        let urls = (0..<3).map { URL(filePath: "/").appending(path: "emoji\($0).png") }
        let reads = Mutex(0)
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }.pngData())
        let store = EmojiImageStore(clock: clock) { _ in
            reads.withLock { $0 += 1 }
            return png
        }

        for url in urls { _ = store.image(for: url) }
        try await waitUntil { urls.allSatisfy { store.image(for: $0) != nil } }
        whileInBackground {
            for url in urls {
                #expect(store.image(for: url) != nil, "バックグラウンド移行時に静止画を破棄しました")
            }
            #expect(reads.withLock { $0 } == 3)
        }
    }

    /// アニメーションする絵文字も、バックグラウンドに移行しても読み込んだアニメーションを破棄しない。読み終えてから行を再描画してレイヤーが参照するまでの間に破棄すると、再描画で再読み込みし、読み終えるとまた破棄されるため。
    @Test func animationsSurviveEnteringTheBackground() async throws {
        let urls = (0..<3).map { URL(filePath: "/").appending(path: "emoji\($0).gif") }
        let reads = Mutex(0)
        let gif = try Self.gif()
        let store = EmojiImageStore(clock: clock) { _ in
            reads.withLock { $0 += 1 }
            return gif
        }

        for url in urls { _ = store.animation(for: url) }
        try await waitUntil { urls.allSatisfy { store.hasFinishedLoadingAnimation(for: $0) } }
        whileInBackground {
            for url in urls {
                #expect(store.animation(for: url) != nil, "バックグラウンド移行時にアニメーションを破棄しました")
            }
            #expect(reads.withLock { $0 } == 3)
        }
    }

    /// 2フレームのGIF。
    private static func gif() throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 2, nil))
        let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary
        for index in 0..<2 {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
                UIColor(white: CGFloat(index) / 2, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            }
            CGImageDestinationAddImage(destination, try #require(image.cgImage), properties)
        }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
