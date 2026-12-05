import SafariServices
import SciaCore
import SwiftUI

/// アプリが端末で使っている大きさを置き場所ごとに見せ、消してよいものを消す画面。
struct StorageView: View {
    /// 測る処理と消す処理。コンポーネントカタログでは、ファイルに触れずに状態を作るために差し替える。
    struct Actions {
        /// 項目を1つ測り終えるたびに、途中の内訳を`progress`に渡し、最後に渡した内訳を返す。
        var measure: @Sendable (_ progress: @escaping @MainActor @Sendable (StorageBreakdown) -> Void) async -> StorageBreakdown
        var remove: @Sendable (StorageBreakdown.Category) async throws -> Void
        /// メディアのキャッシュの、表示済みの段の中身を並べる画面の処理。
        var mediaFiles: MediaCacheView.Actions
        /// メディアのキャッシュの、プリフェッチの段の中身を並べる画面の処理。
        var mediaPrefetch: MediaCacheView.Actions
    }

    let actions: Actions
    @State private var breakdown = StorageBreakdown(items: [], appBytes: nil)
    /// 増やすと測り直す。消したあとに、消した結果を出すために使う。
    @State private var measurement = 0
    /// 消している途中のボタン。消し終えるまで、ほかのボタンも無効にする。
    @State private var removing: StorageRemoveTarget?
    @State private var removeError: ErrorPresentation?
    /// 消す前に確かめているボタン。キャッシュと違い、消すと困ることがあるものだけ確かめる。
    @State private var confirming: StorageRemoveTarget?

    /// - Parameters:
    ///   - removing: 消している途中のボタン。コンポーネントカタログで、消している途中の表示を作るために渡す。
    ///   - removeError: 消せなかったときの説明。コンポーネントカタログで、失敗の表示を作るために渡す。
    init(actions: Actions = .app, removing: StorageRemoveTarget? = nil, removeError: ErrorPresentation? = nil) {
        self.actions = actions
        _removing = State(initialValue: removing)
        _removeError = State(initialValue: removeError)
    }

    var body: some View {
        List {
            Section {
                ForEach(breakdown.shownCategories, id: \.self) { category in
                    switch category {
                    case .mediaFiles:
                        mediaCacheRows(viewed: breakdown.item(.mediaFiles), prefetched: breakdown.item(.mediaPrefetch))
                    case .mediaPrefetch:
                        // メディアのキャッシュの下の段に並べる。
                        EmptyView()
                    case .emojis:
                        emojiRows(breakdown.item(.emojis), rows: breakdown.emojiRows)
                    default:
                        sizeRow(category.title, bytes: breakdown.item(category).map(\.bytes))
                    }
                }
                LabeledContent {
                    size(breakdown.dataBytes.map { .some($0) })
                } label: {
                    Text(StorageBreakdown.totalTitle).bold()
                }
            } header: {
                Text(StorageBreakdown.dataHeader)
            } footer: {
                if breakdown.hasUnmeasuredItems {
                    Text(StorageBreakdown.unmeasuredFooter)
                }
            }
            Section {
                ForEach(StorageRemoveTarget.shown(in: breakdown), id: \.self) { target in
                    removeButton(target, enabled: target.canRemove(in: breakdown))
                }
            } footer: {
                if let removeError {
                    FailureReason(reason: removeError, lead: SettingsTexts.Storage.removeFailureLead)
                        .foregroundStyle(.red)
                }
            }
            Section {
                sizeRow(StorageBreakdown.appTitle, bytes: breakdown.appBytes.map { .some($0) })
            } footer: {
                Text(SettingsTexts.Storage.appSizeFooter)
            }
        }
        .navigationTitle(SettingsPage.storage.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(.withoutRequests, id: measurement) {
            _ = await actions.measure { progress in
                // 測り直すと前の測定はキャンセルされる。キャンセルとここはどちらもメインスレッドで走るので、ここで確かめれば、前の測定が消す前に測った値で上書きしない。
                guard !Task.isCancelled else { return }
                breakdown = breakdown.updated(with: progress)
            }
        }
    }

    /// 名前と大きさの行。測っている途中は、大きさの代わりにスピナーを出す。
    private func sizeRow(_ title: String, bytes: Int64??) -> some View {
        LabeledContent {
            size(bytes)
        } label: {
            Text(title)
        }
    }

    /// 大きさ。`bytes`がnilなら測っている途中、中身がnilなら測れない。
    @ViewBuilder
    private func size(_ bytes: Int64??) -> some View {
        if let bytes {
            Text(Self.text(bytes))
        } else {
            ProgressView()
                .accessibilityLabel(SettingsTexts.Storage.measuring)
        }
    }

    /// メディアのキャッシュを、合計の行の下に、表示済みとプリフェッチの2段に分けて並べる。
    /// 置き場の違う2つを1つの項目として数えつつ、それぞれの大きさと中身を見られるようにする（docs/image-loading.md）。
    @ViewBuilder
    private func mediaCacheRows(viewed: StorageBreakdown.Item?, prefetched: StorageBreakdown.Item?) -> some View {
        let total: Int64?? = if let viewed, let prefetched {
            if let viewedBytes = viewed.bytes, let prefetchedBytes = prefetched.bytes { viewedBytes + prefetchedBytes } else { .some(nil) }
        } else {
            nil
        }
        sizeRow(StorageBreakdown.mediaCacheTitle, bytes: total)
        // 中身を見返して、共有や保存をできるようにする。
        NavigationLink(as: .screen(.settings(.viewedMediaCache))) {
            MediaCacheView(category: .mediaFiles, actions: actions.mediaFiles)
        } label: {
            sizeRow(SettingsPage.viewedMediaCache.rowTitle, bytes: viewed.map(\.bytes))
                .padding(.leading, Self.subrowIndent)
        }
        NavigationLink(as: .screen(.settings(.prefetchedMediaCache))) {
            MediaCacheView(category: .mediaPrefetch, actions: actions.mediaPrefetch)
        } label: {
            sizeRow(SettingsPage.prefetchedMediaCache.rowTitle, bytes: prefetched.map(\.bytes))
                .padding(.leading, Self.subrowIndent)
        }
    }

    /// 絵文字を、合計の行の下に、サーバーごと、Unicodeの絵文字、ほかのサーバーの絵文字の段に分けて並べる（docs/animated-custom-emoji.mdの「設定のストレージでの出し方」）。
    /// 合計は端末で実際に使っている量で、2つのサーバーが同じ画像を使っていれば、その画像はどちらの段にも数える。
    @ViewBuilder
    private func emojiRows(_ item: StorageBreakdown.Item?, rows: [EmojiStorageRow]) -> some View {
        sizeRow(StorageBreakdown.Category.emojis.title, bytes: item.map(\.bytes))
        ForEach(rows, id: \.kind) { row in
            LabeledContent(row.kind.title, value: Self.text(row.bytes))
                .padding(.leading, Self.subrowIndent)
        }
    }

    /// メディアのキャッシュの下の段を、合計の行より下げる幅。
    private static let subrowIndent: CGFloat = 16

    /// 消せる大きさは、上の内訳の値と同じなので出さない。値を並べると、内訳と同じ、選択できない行の形になるため。
    private func removeButton(_ target: StorageRemoveTarget, enabled: Bool) -> some View {
        Button {
            if target.confirmationMessage != nil {
                confirming = target
            } else {
                remove(target)
            }
        } label: {
            HStack {
                Text(target.removeTitle)
                Spacer()
                if removing == target {
                    ProgressView()
                }
            }
        }
        .disabled(removing != nil || !enabled)
        .confirmationDialog(
            target.confirmationTitle,
            isPresented: Binding { confirming == target } set: { if !$0 { confirming = nil } },
            titleVisibility: .visible
        ) {
            Button(SettingsTexts.Storage.remove, role: .destructive) { remove(target) }
        } message: {
            Text(target.confirmationMessage ?? "")
        }
    }

    /// 項目を順に消す。1つ消せなくても残りは消し、最初に消せなかった理由を出す。
    private func remove(_ target: StorageRemoveTarget) {
        removing = target
        removeError = nil
        Task(.withoutRequests) {
            for category in target.categories {
                do {
                    try await actions.remove(category)
                } catch {
                    if removeError == nil { removeError = ErrorPresentation(error) }
                }
            }
            removing = nil
            measurement += 1
        }
    }

    /// iPhoneの設定と同じく、1000バイトを1KBとして、大きさに合った単位で書く。測れないときは「不明」。
    static func text(_ bytes: Int64?) -> String {
        bytes?.formatted(.byteCount(style: .file)) ?? StorageBreakdown.unmeasuredValue
    }
}

extension StorageView.Actions {
    @MainActor
    static var app: Self {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
            preconditionFailure("Info.plistにCFBundleIdentifierがない")
        }
        let locations = StorageLocations(
            container: URL.homeDirectory,
            mediaFiles: AppDependencies.mediaFiles.directory,
            mediaPrefetch: AppDependencies.mediaPrefetchFiles.directory,
            temporary: URL.temporaryDirectory,
            discomfortReports: AppDependencies.discomfortReports.directory,
            preferences: URL.libraryDirectory.appending(path: "Preferences", directoryHint: .isDirectory),
            // URLCacheがファイルを置く場所と名前は公開されていない。iOS 27のシミュレーターで、`URLSession.shared`の応答がここに入るのを確かめた。
            // `currentDiskUsage`は消した直後に古い値を返したため、ファイルを測る。場所が変わると0と数え、その分は「その他」に入る。消すのは公開されたAPIで行う。
            emojis: [AppDependencies.emojiImageDirectory, AppDependencies.customEmojis.directory],
            removableEmojis: AppDependencies.emojiImageFiles.othersDirectory,
            networkCache: ["Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData"].map {
                URL.cachesDirectory.appending(fileName: SafeFileName(bundleIdentifier), directoryHint: .isDirectory).appending(fileName: SafeFileName($0))
            },
            // SFSafariViewControllerがデータを置く場所は公開されていない。iOS 27のシミュレーターで、ここに置くのを確かめた。
            // 場所が変わると0と数え、その分は「その他」に入る。消すのは公開されたAPIで行うので、場所が変わっても消せる。
            inAppSafari: URL.homeDirectory.appending(path: "SystemData/com.apple.SafariViewService", directoryHint: .isDirectory),
            sharedContainer: SharedMediaInbox.app?.root,
            appBundle: Bundle.main.bundleURL
        )
        let launchDate = AppDependencies.processStartDate
        let mediaFiles = AppDependencies.mediaFiles
        let mediaPrefetchFiles = AppDependencies.mediaPrefetchFiles
        let discomfortReports = AppDependencies.discomfortReports
        let clock = AppDependencies.clock
        let emojiImageFiles = AppDependencies.emojiImageFiles
        let customEmojis = AppDependencies.customEmojis
        let emojiThumbnails = AppDependencies.emojiThumbnails
        let oversizedEmojis = AppDependencies.oversizedEmojis
        let glyphArchive = AppDependencies.emojiGlyphArchive
        return Self(
            measure: { progress in
                await StorageBreakdown.measure(
                    locations,
                    launchDate: launchDate,
                    emojiRows: { await emojiRows(files: emojiImageFiles, customEmojis: customEmojis, thumbnails: emojiThumbnails, oversized: oversizedEmojis, glyphs: glyphArchive) },
                    progress: { await progress($0) }
                )
            },
            remove: { category in
                switch category {
                case .mediaFiles:
                    try await mediaFiles.removeCachedFiles()
                case .mediaPrefetch:
                    try await mediaPrefetchFiles.removeCachedFiles()
                case .emojis:
                    // 消すのはBだけ。A、サムネイル、端末に残した`api/v1/custom_emojis`の応答、大きすぎる元の画像の記録は、
                    // 絵文字ピッカーを空白なく出すのに要るか、サーバーの絵文字の数で大きさが決まるので残す（docs/animated-custom-emoji.mdの「端末に置く画像の分け方」）。
                    try await emojiImageFiles.removeOthers()
                    await emojiImageFiles.refreshStats()
                case .networkCache:
                    URLSessionTransport.responseCache?.removeAllCachedResponses()
                    try await waitUntilSettled(locations.networkCache, clock: clock)
                case .temporaryFiles:
                    guard let launchDate else { return }
                    // 前の起動のフォルダーが空になれば消すので、このプロセスがそのフォルダーを作ってからファイルを置くまでの間に消すと、置けずに失敗する。
                    // 置く側はどれも置く直前にフォルダーを作るので、重なるのは消すのと同じ瞬間に添付やダウンロードを始めたときだけで、その操作を失敗として知らせる。
                    // 置いたあとのファイルは、空のときだけ消すので消えない。
                    try await removeTemporaryFiles(in: locations.temporary, addedBefore: launchDate)
                case .inAppSafari:
                    await SFSafariViewController.DataStore.default.clearWebsiteData()
                case .discomfortReports:
                    try discomfortReports.removeAll()
                case .settings, .sharedMedia, .other:
                    preconditionFailure("消せない項目を消そうとした")
                }
            },
            mediaFiles: .app(mediaFiles),
            mediaPrefetch: .app(mediaPrefetchFiles)
        )
    }

    /// 「絵文字」の中の行を数える。リストとサムネイルのファイルを読むので、メインスレッドの外で行う。
    @concurrent
    private static func emojiRows(files: EmojiImageFiles, customEmojis: CustomEmojiCaches, thumbnails: EmojiThumbnails, oversized: OversizedEmojiRecord, glyphs: EmojiGlyphArchive) async -> [EmojiStorageRow] {
        let sizes = await files.sizesByFolderName()
        let sources = await EmojiStorageSources(
            lists: customEmojis.storedLists(),
            listedSizes: sizes.listed,
            othersSizes: sizes.others,
            thumbnailSizes: thumbnails.storedSizes(),
            oversizedURLs: oversized.recordedURLs,
            oversizedBytes: StorageUsage.allocatedSize(of: oversized.file),
            unicodeBytes: glyphs.storedBytes()
        )
        return EmojiStorageRow.rows(sources)
    }

    /// 消し終えるまで待つ。URLCacheは`removeAllCachedResponses()`から戻ったあともファイルを裏で消し続け、終わったことを知らせるAPIもない。
    /// すぐに測り直すと、消す前の大きさを出してしまう。iOS 27のシミュレーターでは、データベースが縮んで大きさが0.1秒以上止まったあとに、
    /// 応答の本文を置く`fsCachedData`がまとめて消えた。そのため、`fsCachedData`が空になり、そのうえで0.1秒おいて大きさが変わらなくなるまで待つ。
    /// 測るのにかかった時間も含めて5秒たっても終わらないときは、そこで測り直す。
    @concurrent
    private static func waitUntilSettled(_ files: [URL], clock: any Clock<Duration>) async throws {
        let size = { files.reduce(0) { $0 + StorageUsage.allocatedSize(of: $1) } }
        let bodies = files.filter { $0.lastPathComponent == "fsCachedData" }
        let elapsed = stopwatch(on: clock)
        var last = size()
        while elapsed() < .seconds(5) {
            try await clock.sleep(for: .milliseconds(100))
            let current = size()
            defer { last = current }
            let bodiesRemoved = bodies.allSatisfy { StorageUsage.allocatedSize(of: $0) == 0 }
            if bodiesRemoved && current == last { return }
        }
    }

    @concurrent
    private static func removeTemporaryFiles(in directory: URL, addedBefore date: Date) async throws {
        try StorageUsage.removeItems(in: directory, addedBefore: date)
    }
}
