import Foundation
import SciaCore
import SciaTesting
import Testing
@testable import Scia

/// アプリで使うダウンロードの処理（`AppDependencies.mediaDownload`）。手順のテストはSciaCoreの`MediaDownloadsTests`にある。
@Suite(.scratch, .failureState)
@MainActor
struct MediaDownloadsTests {
    /// 一時フォルダ内のファイルURLもダウンロードできる。ダミー投稿の動画はファイルURLで渡しているため。
    /// 本番の通信レイヤーは`file:`スキームを開かないため、デバッグ用のモック（`FaultInjectingTransport`）が返す。
    @Test func downloadsDummyFileURL() async throws {
        let directory = TestScratch.url("MediaDownloadsTests")
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appending(path: "source/a.mp4")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("movie".utf8).write(to: source)
        let downloads = MediaDownloads(files: .temporary(), stagingDirectory: directory.appending(path: "staging"), localImageDirectory: nil, download: AppDependencies.mediaDownload)

        let file = try await RequestPurpose.$current.withValue(.action) { try await downloads.fileForSharing(for: source) { _ in } }

        #expect(file.lastPathComponent == "a.mp4")
        #expect(try Data(contentsOf: file) == Data("movie".utf8))
    }
}
