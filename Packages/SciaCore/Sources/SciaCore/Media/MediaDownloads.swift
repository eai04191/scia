public import Foundation
import os
import UniformTypeIdentifiers

/// 添付ファイルの元のファイルを、共有や保存に渡せるようにする。ディスクキャッシュになければダウンロードしておく。
///
/// 動画、GIF、音声は再生をURLから直接行い、ファイルをローカルに持たないため、共有や保存を求められたときにダウンロードする。
/// 画像は表示のために読み込んだ元のファイルがキャッシュにあるが、整理で消えていたら同じように再ダウンロードする。
///
/// 作ると、ダウンロード中のファイルの置き場所を空にする。1つの共有と保存、まとめて共有（`BatchShare`）のどれでも使えるよう、アプリに1つだけ作る。
@MainActor
public final class MediaDownloads {
    /// `url`のファイルを`directory`へダウンロードし、保存先を返す。`onProgress`には0から1の進捗を渡す。
    /// 呼び出し側のタスクを取り消したら、通信も止める。
    public typealias Download = @Sendable (_ url: URL, _ directory: URL, _ onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL

    private let files: MediaFileCache
    /// ダウンロード中のファイルを置く場所。完了したらキャッシュへ移す。
    private let stagingDirectory: URL
    private let localImageDirectory: URL?
    private let download: Download
    private let logger = SciaLog.logger(category: "media")

    /// - Parameters:
    ///   - files: ダウンロードしたファイルを置くキャッシュ（`ImageStores.mediaFiles`）。
    ///   - stagingDirectory: ダウンロード中のファイルを置く場所。前回の起動で中断されたファイルを消すため、初期化時に中身を空にする。
    ///   - localImageDirectory: 「表示をカスタマイズ」で端末に作った画像の置き場所（`SettingsStore.userDisplayImageDirectory`）。ここにある画像はサーバーにないので、ダウンロードせずに渡す。
    ///   - download: ダウンロードする処理。通信の入口でダウンロードするなら`network(_:)`。
    public init(
        files: MediaFileCache,
        stagingDirectory: URL = .temporaryDirectory.appending(path: "MediaDownloads"),
        localImageDirectory: URL?,
        download: @escaping Download
    ) {
        self.files = files
        self.stagingDirectory = stagingDirectory
        self.localImageDirectory = localImageDirectory
        self.download = download
        try? FileManager.default.removeItem(at: stagingDirectory)
    }

    /// `url`のファイルの、共有や保存に渡すコピーを返す。キャッシュになければダウンロードしてからコピーする。
    /// 使う人が選択した操作なので、`RequestPurpose.action`を名乗って呼ぶ。自動の通信が止められている間も送る。
    /// - Parameter onProgress: ダウンロード開始時に0、その後は0から1の進捗をメインアクターで受け取る。キャッシュにあれば呼ばない。
    public func fileForSharing(for url: URL, onProgress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        if url.isFileURL, let localImageDirectory, url.deletingLastPathComponent().standardizedFileURL.path == localImageDirectory.standardizedFileURL.path {
            let generation = await files.generation
            let name = await MediaOriginalFileName.name(ofFileAt: url, for: url) ?? url.lastPathComponent
            let data = try Data(contentsOf: url)
            _ = try await files.store(data, named: name, for: url, generation: generation)
        }
        if let copy = try await files.copyForSharing(for: url) {
            return copy
        }
        try Task.checkCancellation()
        let generation = await files.generation
        onProgress(0)
        let folder = stagingDirectory.appending(fileName: SafeFileName(UUID().uuidString), directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let downloaded = try await download(url, folder) { fraction in
                Task(.withoutRequests) { @MainActor in onProgress(fraction) }
            }
            let name = await MediaOriginalFileName.name(ofFileAt: downloaded, for: url) ?? downloaded.lastPathComponent
            _ = try await files.store(movingFile: downloaded, named: name, for: url, generation: generation)
            // 置いたものは最後に使ったものとして整理で残るため、ここで見つからないのは置いた直後に消された異常な場合だけ。
            guard let copy = try await files.copyForSharing(for: url) else { throw CocoaError(.fileNoSuchFile) }
            return copy
        } catch {
            if !Task.isCancelled {
                logger.error("media download failed host=\(SciaLog.host(of: url), privacy: .public) url=\(url.absoluteString, privacy: .private(mask: .hash)): \(SciaLog.describe(error), privacy: .public)")
            }
            throw error
        }
    }

    /// 通信の入口（`HTTPClient`）でダウンロードする処理。共有先でファイル名として見えるため、名前はURLのものを残し、拡張子がなければ応答の形式から付ける。
    /// 2xx以外の応答は、本文を添付ファイルとして残さずに`HTTPStatusError`で失敗させる。
    public nonisolated static func network(_ http: HTTPClient) -> Download {
        { url, folder, onProgress in
            let (location, response) = try await http.download(URLRequest(url: url), limit: ResponseLimit.download, scope: .host, progress: onProgress)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(fileName: SafeFileName(fileName(for: url, mimeType: response.mimeType), fallback: "media"))
            try FileManager.default.moveItem(at: location, to: file)
            return file
        }
    }

    /// 置くファイルの名前。URLの最後の部分を使い、拡張子がなければ`mimeType`から付ける。
    /// URLの最後の部分はサーバーが決め、`%2F`で区切りを入れられるため、`SafeFileName`でダウンロード先フォルダーの直下に収める。
    nonisolated static func fileName(for url: URL, mimeType: String?) -> String {
        let name = SafeFileName(url.lastPathComponent, fallback: "media").value
        guard URL(filePath: name).pathExtension.isEmpty,
              let pathExtension = mimeType.flatMap({ UTType(mimeType: $0) })?.preferredFilenameExtension
        else { return name }
        return "\(name).\(pathExtension)"
    }
}
