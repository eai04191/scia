public import Foundation

/// アカウントのアバター、添付ファイル、カスタム絵文字の画像ストアを、保存場所、読み込み方法、再読み込み間隔とともに組み立てる。アプリで1つ作成し、全アカウントで共有する。
///
/// - アバターは、API外の画像として読み込む（`RemoteFetch`）
/// - 添付ファイルは、範囲指定で読めるところは範囲で読み込み（`MediaRangeDownload`）、ビューアで開いた画像の元ファイルは`mediaFiles`に、
///   開く前にプリフェッチした画像は`mediaPrefetchFiles`に分けて保存する。プリフェッチした画像で、開いた画像を押し出したり、ストレージ画面に並べたりしないため
/// - カスタム絵文字は、API外の画像として読み込み、取得した画像を`emojiImageFiles`に保存して、次からは通信せずに読み込む（`StoredImageFetch`）。
///   画像を読み込めたら元サイズを`customEmojis`へ渡し、サーバーが縦横比を返さない絵文字の縦横比をリストに残す
/// - 読み込めなかった画像を再読み込みする間隔は、`TuningCatalog.imageRetry(in:)`で読み込みごとに決める
///
/// サムネイルにどの画像を読み込むかの条件は、`NetworkConditionsMonitor.thumbnailPolicy(settings:tuning:)`で作る。
@MainActor
public final class ImageStores<Image: AnyObject & Sendable> {
    public let avatars: AvatarImageStore<Image>
    /// 添付ファイルの元ファイルを保存するディスクキャッシュ。ビューアで開いた画像の元ファイルと、共有や保存のためにダウンロードした動画などを保存する。
    public let mediaFiles: MediaFileCache
    /// ビューアで開く画像をプリフェッチして保存する場所。
    public let mediaPrefetchFiles: MediaFileCache
    public let media: MediaImageStore<Image>
    /// 本文、名前、リアクション、絵文字ピッカーに出すカスタム絵文字の画像。
    public let emojis: EmojiImageStore<Image>
    /// カスタム絵文字の画像と、それに付随する記録を保存するフォルダー。
    public let emojiImageDirectory: URL
    /// カスタム絵文字の画像を保存する場所。端末に残した`api/v1/custom_emojis`の応答に載っているか（A）、いないか（B）で分けて保存する。
    /// ログアウトしても全部は消さない。公開画像であり、同じサーバーのほかのアカウントも使うため。応答を削除したときに、載らなくなったAだけを消す。
    public let emojiImageFiles: EmojiImageFiles
    /// 大きすぎてアニメーションできないと分かった元画像の記録。画像と一緒に消えるよう、同じフォルダーに置く。
    /// 画像の保存場所の中には置かない。`MediaFileCache`は、保存場所直下のキャッシュ用フォルダーでないものを整理時に削除するため。
    public let oversizedEmojis: OversizedEmojiRecord
    /// 絵文字ピッカーで、静止画が届くまでの間に描画するサムネイル。画像と一緒に消えるよう、同じフォルダーに置く。
    public let emojiThumbnails: EmojiThumbnails
    /// サーバーごとのカスタム絵文字のリスト。端末に保存し、絵文字ピッカーを開いたときに読み込み中を挟まずに並べる。
    public let customEmojis: CustomEmojiCaches

    /// プリフェッチした画像の保存場所の上限。
    static var prefetchSizeLimit: Int { 100 * 1_024 * 1_024 }

    /// - Parameters:
    ///   - network: ネットワーク状態の監視。小さく読み込んだ絵文字を、大きい画像に再読み込みしてよい回線かを決める。
    ///   - maker: 読み込んだ画像から、描画用の画像の型を作る。
    ///   - localData: 通信せずに返せる画像（端末で作ったサンプル画像など）。返せなければnil。範囲指定で読み込むときは使わない。
    ///   - mediaFiles: 添付ファイルの元ファイルの保存場所。省略すると`MediaFileCache`の既定の保存場所。テストでは一時フォルダーを渡す。
    ///   - mediaPrefetchFiles: プリフェッチした画像の保存場所。省略するとキャッシュフォルダーの`MediaPrefetch`。
    ///   - customEmojis: カスタム絵文字のリストの保存場所。省略すると`CustomEmojiCaches`の既定の保存場所。
    ///   - emojiImageDirectory: カスタム絵文字の画像と、それに付随する記録を保存するフォルダー。省略するとキャッシュフォルダーの`EmojiImages`。
    public init(
        http: HTTPClient,
        tuning: TuningStore,
        network: NetworkConditionsMonitor,
        settings: AppSettings,
        maker: PlatformImageMaker<Image>,
        clock: any Clock<Duration> = SystemTime.clock,
        localData: @escaping @Sendable (URL) async -> Data? = { _ in nil },
        mediaFiles: MediaFileCache? = nil,
        mediaPrefetchFiles: MediaFileCache? = nil,
        customEmojis: CustomEmojiCaches? = nil,
        emojiImageDirectory: URL? = nil
    ) {
        let mediaFiles = mediaFiles ?? MediaFileCache()
        let mediaPrefetchFiles = mediaPrefetchFiles ?? MediaFileCache(
            directory: .cachesDirectory.appending(path: "MediaPrefetch"),
            sharingDirectory: .temporaryDirectory.appending(path: "MediaPrefetchSharing"),
            sizeLimit: Self.prefetchSizeLimit
        )
        let userDisplayImageDirectory = settings.store.userDisplayImageDirectory
        let remoteFetch = RemoteFetch(client: http)
        let retryPolicy: @MainActor () -> RetrySchedule.Policy = { TuningCatalog.imageRetry(in: tuning) }
        avatars = AvatarImageStore(clock: clock, retryPolicy: retryPolicy, maker: maker) { url in
            if url.isFileURL, url.deletingLastPathComponent().standardizedFileURL.path == userDisplayImageDirectory.standardizedFileURL.path {
                return try Data(contentsOf: url)
            }
            if let data = await localData(url) {
                return data
            }
            return try await remoteFetch.data(from: url)
        }
        self.mediaFiles = mediaFiles
        self.mediaPrefetchFiles = mediaPrefetchFiles
        media = MediaImageStore(files: mediaFiles, prefetchedFiles: mediaPrefetchFiles, clock: clock, retryPolicy: retryPolicy, maker: maker) { url, range in
            if url.isFileURL, url.deletingLastPathComponent().standardizedFileURL.path == userDisplayImageDirectory.standardizedFileURL.path {
                return try Data(contentsOf: url)
            }
            if range == nil, let data = await localData(url) {
                return data
            }
            return try await MediaRangeDownload.data(from: url, range: range, remoteFetch: remoteFetch, http: http)
        }
        let customEmojis = customEmojis ?? CustomEmojiCaches(clock: clock)
        self.customEmojis = customEmojis
        let emojiImageDirectory = emojiImageDirectory ?? .cachesDirectory.appending(path: "EmojiImages")
        self.emojiImageDirectory = emojiImageDirectory
        let emojiImageFiles = EmojiImageFiles(
            directory: emojiImageDirectory,
            sharingDirectory: .temporaryDirectory.appending(path: "EmojiImageSharing")
        )
        self.emojiImageFiles = emojiImageFiles
        let oversizedEmojis = OversizedEmojiRecord(file: emojiImageDirectory.appending(path: "oversized.json"))
        self.oversizedEmojis = oversizedEmojis
        let stored = StoredImageFetch(files: emojiImageFiles) { try await remoteFetch.data(from: $0) }
        emojis = EmojiImageStore(
            clock: clock,
            retryPolicy: retryPolicy,
            maker: maker,
            upgradePurpose: { network.usePolicy(settings: settings).emojiUpgrade },
            storedData: { url in
                if let data = await localData(url) {
                    return data
                }
                return await emojiImageFiles.data(for: url)
            },
            storedWriteCount: { emojiImageFiles.writeCount }
        ) { url in
            if let data = await localData(url) {
                return data
            }
            return try await stored.data(from: url)
        }
        emojis.onDiscard = { await stored.discard($0) }
        emojis.oversized = oversizedEmojis
        let emojiThumbnails = EmojiThumbnails(
            file: emojiImageDirectory.appending(path: "thumbnails.bin"),
            pixelHeight: Int(tuning.value(of: TuningCatalog.composeEmojiPaletteThumbnailHeight))
        )
        self.emojiThumbnails = emojiThumbnails
        // 絵文字ピッカーに出る、応答に載っている絵文字だけを追加する。他サーバーの絵文字まで追加すると、タイムラインを読むほど際限なく増えるため。
        emojis.onStillDecoded = { url, image in
            guard emojiImageFiles.isListed(url) else { return }
            emojiThumbnails.add(url, image: image)
        }
        emojis.onSourceSize = { [customEmojis] url, width, height in customEmojis.learn(url, width: width, height: height) }
    }
}
