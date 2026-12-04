import Foundation
import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct MediaDownloadsTests {
    private func makeStaging() -> URL {
        TestScratch.url("MediaDownloadsTests")
    }

    @Test func sharesCustomAvatarWithoutDownloadingOrDeletingOriginal() async throws {
        let directory = TestScratch.url("custom-avatar")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = directory.appending(path: "image")
        let data = Data([1, 2, 3])
        try data.write(to: original)
        let files = MediaFileCache.temporary()
        let downloads = MediaDownloads(files: files, stagingDirectory: makeStaging(), localImageDirectory: directory) { _, _, _ in
            Issue.record("ローカル画像を通信で取得しようとした")
            throw CancellationError()
        }
        let copy = try await downloads.fileForSharing(for: original) { _ in }
        #expect(copy != original)
        #expect(try Data(contentsOf: copy) == data)
        await files.removeAll()
        #expect(try Data(contentsOf: original) == data)
    }

    /// ダウンロードしたファイルはキャッシュに保存し、同じ添付ファイルを再度共有するときは再ダウンロードしない。共有先に渡すのは毎回キャッシュのコピー。
    @Test func reusesCachedFileAndReturnsCopies() async throws {
        let files = MediaFileCache.temporary()
        let count = Mutex(0)
        let downloads = MediaDownloads(files: files, stagingDirectory: makeStaging()) { url, folder, onProgress in
            count.withLock { $0 += 1 }
            onProgress(1)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: url.lastPathComponent)
            try Data("movie".utf8).write(to: file)
            return file
        }
        let url = try #require(URL(string: "https://files.example.social/original/a.mp4"))

        let first = try await downloads.fileForSharing(for: url) { _ in }
        let second = try await downloads.fileForSharing(for: url) { _ in }

        #expect(first != second)
        #expect(first.lastPathComponent == "a.mp4")
        #expect(try Data(contentsOf: second) == Data("movie".utf8))
        #expect(first.path.hasPrefix(files.sharingDirectory.path))
        #expect(count.withLock { $0 } == 1)
        #expect(await files.contains(url))
    }

    /// ログアウトでキャッシュを削除したら、それ以前に開始したダウンロードが完了してもキャッシュに書き戻さない。
    @Test func doesNotStoreDownloadStartedBeforeRemoval() async throws {
        let files = MediaFileCache.temporary()
        let gate = Gate()
        let downloads = MediaDownloads(files: files, stagingDirectory: makeStaging()) { url, folder, _ in
            try await gate.wait()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: url.lastPathComponent)
            try Data("movie".utf8).write(to: file)
            return file
        }
        let url = try #require(URL(string: "https://files.example.social/original/a.mp4"))

        let sharing = Task { try await downloads.fileForSharing(for: url) { _ in } }
        try await waitUntil { gate.waiterCount == 1 }
        await files.removeAll()
        gate.open()

        await #expect(throws: CancellationError.self) { try await sharing.value }
        #expect(await !files.contains(url))
        #expect(!FileManager.default.fileExists(atPath: files.sharingDirectory.path()))
    }

    /// キャッシュにあればダウンロードしないため、進捗を通知しない。ダウンロードするときは、開始時点で進捗0を通知する。
    @Test func reportsProgressOnlyWhenDownloading() async throws {
        let files = MediaFileCache.temporary()
        let downloads = MediaDownloads(files: files, stagingDirectory: makeStaging()) { url, folder, _ in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: url.lastPathComponent)
            try Data("movie".utf8).write(to: file)
            return file
        }
        let url = try #require(URL(string: "https://files.example.social/original/a.mp4"))
        var reported: [Double] = []

        _ = try await downloads.fileForSharing(for: url) { reported.append($0) }
        #expect(reported == [0])
        _ = try await downloads.fileForSharing(for: url) { reported.append($0) }
        #expect(reported == [0])
    }

    /// キャッシュ整理で消えた画像を再ダウンロードしたときも、拡張子は実際のデータ形式に合わせる。URLの拡張子と中身が異なると、写真ライブラリに保存できなくなるため。
    @Test func namesImageByItsFormat() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format).image { context in
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }.pngData())
        let downloads = MediaDownloads(files: .temporary(), stagingDirectory: makeStaging()) { url, folder, _ in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: url.lastPathComponent)
            try png.write(to: file)
            return file
        }
        let url = try #require(URL(string: "https://files.example.social/original/abc.jpg"))

        let file = try await downloads.fileForSharing(for: url) { _ in }

        #expect(file.lastPathComponent == "abc.png")
    }

    /// ダウンロードに失敗したファイルはキャッシュせず、次回リクエスト時に再ダウンロードする。
    @Test func doesNotKeepFailedDownload() async throws {
        let files = MediaFileCache.temporary()
        let downloads = MediaDownloads(files: files, stagingDirectory: makeStaging()) { _, _, _ in throw URLError(.notConnectedToInternet) }
        let url = try #require(URL(string: "https://files.example.social/original/a.mp4"))

        await #expect(throws: URLError.self) { try await downloads.fileForSharing(for: url) { _ in } }
        #expect(await files.contains(url) == false)
    }

    /// 共有先でファイル名が表示されるため、URL上のファイル名を維持する。拡張子がなければレスポンスのMIMEタイプから補完する。
    @Test(arguments: [
        ("https://x.example/media/a.mp4", "video/mp4", "a.mp4"),
        ("https://x.example/media/abc", "video/mp4", "abc.mp4"),
        ("https://x.example/media/abc", nil, "abc"),
        ("https://x.example/", "audio/mpeg", "media.mp3"),
    ])
    func fileNameKeepsURLNameAndAddsExtension(url: String, mimeType: String?, expected: String) throws {
        #expect(MediaDownloads.fileName(for: try #require(URL(string: url)), mimeType: mimeType) == expected)
    }

    /// URLの末尾コンポーネントはサーバー側で決められ、`%2F`でパス区切りを含められる。スラッシュや先頭の`.`を残すと、保存先がダウンロードフォルダの外に出てしまう。
    @Test(arguments: ["https://x.example/media/..%2F..%2Fescaped.png", "https://x.example/media/..", "https://x.example/media/.hidden"])
    func fileNameStaysInsideTheFolder(url: String) throws {
        let name = MediaDownloads.fileName(for: try #require(URL(string: url)), mimeType: "image/png")

        #expect(!name.contains("/"))
        #expect(!name.hasPrefix("."))
    }

    /// サーバーがエラーを返したら、レスポンス本文を添付ファイルとして保存せず失敗にする。保存すると共有時に破損ファイルを渡してしまい、
    /// サーバー復旧後も再ダウンロードできなくなる。
    @Test func failsOnHTTPErrorWithoutKeepingBody() async throws {
        URLProtocol.registerClass(NotFoundProtocol.self)
        defer { URLProtocol.unregisterClass(NotFoundProtocol.self) }
        let files = MediaFileCache.temporary()
        let downloads = MediaDownloads(files: files, stagingDirectory: makeStaging())
        let url = try #require(URL(string: "https://\(NotFoundProtocol.host)/media/a.mp4"))

        // 共有と保存はユーザー操作（`.action`）としてリクエストする（本番では`MediaTransfers`が指定する）。
        await #expect(throws: HTTPStatusError(statusCode: 404)) {
            try await RequestPurpose.$current.withValue(.action) { try await downloads.fileForSharing(for: url) { _ in } }
        }
        #expect(await files.contains(url) == false)
    }

    /// 一時フォルダ内のファイルURLもダウンロードできる。ダミー投稿の動画はファイルURLで渡しているため。
    /// 本番の通信レイヤーは`file:`スキームを開かないため、デバッグ用のモック（`FaultInjectingTransport`）が返す。
    @Test func downloadsDummyFileURL() async throws {
        let directory = makeStaging()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appending(path: "source/a.mp4")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("movie".utf8).write(to: source)
        let downloads = MediaDownloads(files: .temporary(), stagingDirectory: directory.appending(path: "staging"))

        let file = try await RequestPurpose.$current.withValue(.action) { try await downloads.fileForSharing(for: source) { _ in } }

        #expect(file.lastPathComponent == "a.mp4")
        #expect(try Data(contentsOf: file) == Data("movie".utf8))
    }
}

/// 指定されたホストへの通信に対して404を返す。
private final class NotFoundProtocol: URLProtocol {
    static let host = "media-downloads-tests.invalid"

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == host
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("<html>Not Found</html>".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
