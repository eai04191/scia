import Foundation
import ImageIO
import SciaTesting
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import SciaCore

@Suite(.scratch)
@MainActor
struct MediaDownloadsTests {
    private func makeStaging() -> URL {
        TestScratch.url("MediaDownloadsTests")
    }

    private func makeFiles() -> MediaFileCache {
        let root = TestScratch.url("MediaFileCache")
        return MediaFileCache(directory: root.appending(path: "cache"), sharingDirectory: root.appending(path: "sharing")) { Date(timeIntervalSince1970: 0) }
    }

    @Test func sharesCustomAvatarWithoutDownloadingOrDeletingOriginal() async throws {
        let directory = TestScratch.url("custom-avatar")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = directory.appending(path: "image")
        let data = Data([1, 2, 3])
        try data.write(to: original)
        let files = makeFiles()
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
        let files = makeFiles()
        let count = Mutex(0)
        let downloads = MediaDownloads(files: files, stagingDirectory: makeStaging(), localImageDirectory: nil) { url, folder, onProgress in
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
        let files = makeFiles()
        let gate = Gate()
        let downloads = MediaDownloads(files: files, stagingDirectory: makeStaging(), localImageDirectory: nil) { url, folder, _ in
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
        let files = makeFiles()
        let downloads = MediaDownloads(files: files, stagingDirectory: makeStaging(), localImageDirectory: nil) { url, folder, _ in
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
        let png = try Self.png()
        let downloads = MediaDownloads(files: makeFiles(), stagingDirectory: makeStaging(), localImageDirectory: nil) { url, folder, _ in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: url.lastPathComponent)
            try png.write(to: file)
            return file
        }
        let url = try #require(URL(string: "https://files.example.social/original/abc.jpg"))

        let file = try await downloads.fileForSharing(for: url) { _ in }

        #expect(file.lastPathComponent == "abc.png")
    }

    /// ダウンロードの途中のファイルは、終えたあとも失敗したあとも残さない。前に起動したときに残った分は、作ったときに消す。
    @Test func leavesNothingInStagingDirectory() async throws {
        let staging = makeStaging()
        let leftover = staging.appending(path: "interrupted/a.mp4")
        try FileManager.default.createDirectory(at: leftover.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("half".utf8).write(to: leftover)
        let fails = Mutex(false)
        let downloads = MediaDownloads(files: makeFiles(), stagingDirectory: staging, localImageDirectory: nil) { url, folder, _ in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: url.lastPathComponent)
            try Data("movie".utf8).write(to: file)
            if fails.withLock({ $0 }) { throw URLError(.networkConnectionLost) }
            return file
        }
        #expect(!FileManager.default.fileExists(atPath: leftover.path))

        _ = try await downloads.fileForSharing(for: try #require(URL(string: "https://files.example.social/original/a.mp4"))) { _ in }
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)

        fails.withLock { $0 = true }
        await #expect(throws: URLError.self) {
            try await downloads.fileForSharing(for: try #require(URL(string: "https://files.example.social/original/b.mp4"))) { _ in }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)
    }

    private static func png() throws -> Data {
        let context = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// ダウンロードに失敗したファイルはキャッシュせず、次回リクエスト時に再ダウンロードする。
    @Test func doesNotKeepFailedDownload() async throws {
        let files = makeFiles()
        let downloads = MediaDownloads(files: files, stagingDirectory: makeStaging(), localImageDirectory: nil) { _, _, _ in throw URLError(.notConnectedToInternet) }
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
        let files = makeFiles()
        let http = HTTPClient(transport: RoutedTransport { _ in (404, Data("<html>Not Found</html>".utf8)) })
        let downloads = MediaDownloads(files: files, stagingDirectory: makeStaging(), localImageDirectory: nil, download: MediaDownloads.network(http))
        let url = try #require(URL(string: "https://files.example.social/original/a.mp4"))

        await #expect(throws: HTTPStatusError(statusCode: 404)) {
            try await RequestPurpose.$current.withValue(.action) { try await downloads.fileForSharing(for: url) { _ in } }
        }
        #expect(await files.contains(url) == false)
    }

    /// 通信の入口でダウンロードしたファイルを、URLのファイル名のまま渡す。
    @Test func downloadsThroughHTTPClient() async throws {
        let transport = RoutedTransport { _ in (200, Data("movie".utf8)) }
        let downloads = MediaDownloads(files: makeFiles(), stagingDirectory: makeStaging(), localImageDirectory: nil, download: MediaDownloads.network(HTTPClient(transport: transport)))
        let url = try #require(URL(string: "https://files.example.social/original/a.mp4"))

        let file = try await RequestPurpose.$current.withValue(.action) { try await downloads.fileForSharing(for: url) { _ in } }
        #expect(file.lastPathComponent == "a.mp4")
        #expect(try Data(contentsOf: file) == Data("movie".utf8))
        #expect(transport.requests.map(\.url) == [url])
    }
}
