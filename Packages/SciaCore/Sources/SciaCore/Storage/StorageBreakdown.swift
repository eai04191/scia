public import Foundation

/// アプリが端末で使っている容量の内訳。設定の「iPhoneストレージ」の「書類とデータ」を、置き場所ごとに分けたもの。
/// 項目ごとに測り終えたものから入り、まだ測っている項目は`item(_:)`がnilを返す。
public struct StorageBreakdown: Sendable, Equatable {
    public enum Category: Sendable, Hashable, CaseIterable {
        /// 添付ファイルの元データのキャッシュ。
        case mediaFiles
        /// ビューアで開く画像をプリフェッチした置き場。開いていない画像なので、メディアのキャッシュとは分ける。
        case mediaPrefetch
        /// カスタム絵文字とUnicodeの絵文字の画像と、サーバーごとのカスタム絵文字のリスト。
        case emojis
        /// 通信の応答のキャッシュ（URLCache）。
        case networkCache
        /// 一時ファイル。投稿欄の添付、共有や保存に渡すコピー、ダウンロードの途中のファイル。
        case temporaryFiles
        /// アプリ内のSafari（SFSafariViewController）が持つ、サイトのキャッシュやCookie。
        case inAppSafari
        case discomfortReports
        case settings
        /// 共有拡張からアプリへ渡す途中のメディア（App Groupのコンテナ）。
        case sharedMedia
        /// ほかに集計した項目のどれにも該当しない残り。
        case other
    }

    public struct Item: Sendable, Equatable {
        public let category: Category
        /// サイズ（バイト）。アプリから中を読めず計測できないときはnil。
        public let bytes: Int64?
        /// そのうち、現在削除してよいサイズ（バイト）。計測できないときはnil。
        public let removableBytes: Int64?

        public init(category: Category, bytes: Int64?, removableBytes: Int64? = 0) {
            self.category = category
            self.bytes = bytes
            self.removableBytes = removableBytes
        }
    }

    private var measured: [Category: Item]
    /// 「絵文字」の中に並べる行。「絵文字」を測り終えるまでは空。
    public private(set) var emojiRows: [EmojiStorageRow]
    /// アプリ本体（バンドル）の大きさ。測り終えるまではnil。
    public private(set) var appBytes: Int64?
    /// 「その他」を出すための、コンテナの合計と、測った項目のうちコンテナの中にある分。
    private var containerBytes: Int64?
    private var insideBytes: [Category: Int64] = [:]

    /// - Parameter items: 測り終えた項目。ない項目は測っている途中として扱う。
    public init(items: [Item], emojiRows: [EmojiStorageRow] = [], appBytes: Int64?) {
        measured = Dictionary(items.map { ($0.category, $0) }, uniquingKeysWith: { $1 })
        self.emojiRows = emojiRows
        self.appBytes = appBytes
    }

    /// 測り終えた項目を、`Category.allCases`の順に並べたもの。
    public var items: [Item] {
        Category.allCases.compactMap { measured[$0] }
    }

    /// 測り終えた項目。測っている途中ならnil。
    public func item(_ category: Category) -> Item? {
        measured[category]
    }

    /// すべての項目とアプリ本体を測り終えた。
    public var isComplete: Bool {
        appBytes != nil && Category.allCases.allSatisfy { measured[$0] != nil }
    }

    /// 書類とデータの合計。測れない項目は入れない。測っている途中の項目があればnil。
    public var dataBytes: Int64? {
        guard Category.allCases.allSatisfy({ measured[$0] != nil }) else { return nil }
        return items.reduce(0) { $0 + ($1.bytes ?? 0) }
    }

    /// 測れない項目がある。合計は、iPhoneの設定の「書類とデータ」より小さくなる。
    public var hasUnmeasuredItems: Bool {
        measured.values.contains { $0.bytes == nil }
    }

    /// 内訳に並べる項目。違和感レポートは、測り終えて残っていると分かるまで出さない。
    public var shownCategories: [Category] {
        Category.allCases.filter { category in
            guard let item = measured[category] else { return category != .discomfortReports }
            return category.isShown(bytes: item.bytes)
        }
    }

    /// 測り直している途中の内訳`newer`に、まだ測り直していない項目の前の値を残して重ねる。測り直すたびにすべての行を測っている途中に戻さないため。
    public func updated(with newer: StorageBreakdown) -> StorageBreakdown {
        var result = newer
        result.measured.merge(measured) { newer, _ in newer }
        if newer.measured[.emojis] == nil { result.emojiRows = emojiRows }
        if result.appBytes == nil { result.appBytes = appBytes }
        return result
    }

    fileprivate mutating func record(_ part: MeasuredPart) {
        switch part {
        case let .item(item, inside, emojiRows):
            measured[item.category] = item
            insideBytes[item.category] = inside
            if let emojiRows { self.emojiRows = emojiRows }
        case let .container(bytes):
            containerBytes = bytes
        case let .app(bytes):
            appBytes = bytes
        }
        // 残りは、コンテナの合計から、コンテナの中にある項目を引いて出すので、ほかの項目をすべて測り終えてから出す。
        let others = Category.allCases.filter { $0 != .other }
        if measured[.other] == nil, let containerBytes, others.allSatisfy({ insideBytes[$0] != nil }) {
            let counted = others.reduce(0) { $0 + (insideBytes[$1] ?? 0) }
            measured[.other] = Item(category: .other, bytes: max(0, containerBytes - counted))
        }
    }
}

/// 測る処理の1回分の結果。
private enum MeasuredPart: Sendable {
    /// - Parameters:
    ///   - inside: 項目のうち、コンテナの中にある大きさ。
    ///   - emojiRows: 「絵文字」の中に並べる行。「絵文字」のときだけ渡す。
    case item(StorageBreakdown.Item, inside: Int64, emojiRows: [EmojiStorageRow]?)
    /// コンテナ全体の大きさ。
    case container(Int64)
    case app(Int64)
}

/// 内訳を測る置き場所。
public struct StorageLocations: Sendable {
    /// アプリのデータのコンテナ（ホームディレクトリ）。
    public var container: URL
    public var mediaFiles: URL
    public var mediaPrefetch: URL
    public var temporary: URL
    public var discomfortReports: URL
    public var preferences: URL
    /// 絵文字の画像と、カスタム絵文字のリストを置く場所。
    public var emojis: [URL]
    /// 絵文字のうち、「キャッシュを消去」で消すもの（ほかのサーバーの絵文字の画像を置くB）の場所。
    public var removableEmojis: URL
    /// 通信の応答のキャッシュ（URLCache）のファイル。
    public var networkCache: [URL]
    /// アプリ内のSafariのデータを置く場所。
    public var inAppSafari: URL
    /// 共有拡張からアプリへ渡す途中のメディアを置く、App Groupのコンテナの中のフォルダー。App Groupを使えないときはnil。
    public var sharedContainer: URL?
    public var appBundle: URL

    public init(container: URL, mediaFiles: URL, mediaPrefetch: URL, temporary: URL, discomfortReports: URL, preferences: URL, emojis: [URL], removableEmojis: URL, networkCache: [URL], inAppSafari: URL, sharedContainer: URL?, appBundle: URL) {
        self.container = container
        self.mediaFiles = mediaFiles
        self.mediaPrefetch = mediaPrefetch
        self.temporary = temporary
        self.discomfortReports = discomfortReports
        self.preferences = preferences
        self.emojis = emojis
        self.removableEmojis = removableEmojis
        self.networkCache = networkCache
        self.inAppSafari = inAppSafari
        self.sharedContainer = sharedContainer
        self.appBundle = appBundle
    }
}

extension StorageBreakdown {
    /// 置き場所ごとの大きさを、内訳に並べる順に1つずつ測り、測り終えるたびに途中の内訳を`progress`に渡す。
    /// ファイルを1つずつたどるので、メインスレッドの外で行う。キャンセルされたら、測っていた項目を渡さず、次の項目を測らずに戻る。
    /// - Parameters:
    ///   - launchDate: このプロセスを起動した日時。一時ファイルは、これより前に置いたものだけを消してよいものとして数える。
    ///     下書きの添付やダウンロードの途中のファイルはどれもこのプロセスが作るもので、起動より前のものはどこからも使っていないため。nilなら一時ファイルを消さない。
    ///   - emojiRows: 「絵文字」の中に並べる行を数える。
    /// - Returns: 最後に渡した内訳。
    @concurrent
    @discardableResult
    public static func measure(
        _ locations: StorageLocations,
        launchDate: Date?,
        emojiRows: @escaping @Sendable () async -> [EmojiStorageRow] = { [] },
        progress: @escaping @Sendable (StorageBreakdown) async -> Void = { _ in }
    ) async -> StorageBreakdown {
        var breakdown = StorageBreakdown(items: [], appBytes: nil)
        for part in parts(locations, launchDate: launchDate, emojiRows: emojiRows) {
            if Task.isCancelled { break }
            let measured = await part()
            if Task.isCancelled { break }
            breakdown.record(measured)
            await progress(breakdown)
        }
        return breakdown
    }

    /// 内訳に並べる順の、測る処理。最後に、「その他」を出すためのコンテナの合計と、アプリ本体を測る。
    private static func parts(_ locations: StorageLocations, launchDate: Date?, emojiRows: @escaping @Sendable () async -> [EmojiStorageRow]) -> [@Sendable () async -> MeasuredPart] {
        let container = locations.container
        /// 置き場所ごとの大きさを測り、コンテナの中にある分と合わせて返す。Macでは一時ファイルがコンテナの外にあるため、中にあるかを確かめてから数える。
        let sizes = { @Sendable (urls: [URL]) -> (total: Int64, inside: Int64) in
            urls.reduce((Int64(0), Int64(0))) { sum, url in
                let size = StorageUsage.allocatedSize(of: url)
                return (sum.0 + size, sum.1 + (isInside(url, container) ? size : 0))
            }
        }
        let removable = { @Sendable (category: Category, urls: [URL]) -> MeasuredPart in
            let size = sizes(urls)
            return .item(Item(category: category, bytes: size.total, removableBytes: size.total), inside: size.inside, emojiRows: nil)
        }
        return [
            { removable(.mediaFiles, [locations.mediaFiles]) },
            { removable(.mediaPrefetch, [locations.mediaPrefetch]) },
            {
                let rows = await emojiRows()
                let size = sizes(locations.emojis)
                let item = Item(category: .emojis, bytes: size.total, removableBytes: StorageUsage.allocatedSize(of: locations.removableEmojis))
                return .item(item, inside: size.inside, emojiRows: rows)
            },
            { removable(.networkCache, locations.networkCache) },
            {
                let size = sizes([locations.temporary])
                let leftovers = launchDate.map { StorageUsage.allocatedSize(in: locations.temporary, addedBefore: $0) } ?? 0
                return .item(Item(category: .temporaryFiles, bytes: size.total, removableBytes: leftovers), inside: size.inside, emojiRows: nil)
            },
            {
                // 実機では、アプリ内のSafariのデータはSafariサービスの所有物で、アプリからは中を読めない（iOS 27のiPhone SE 3で確認済み）。
                // 0と出すと、何もないように見えて消すボタンも無効になるため、測れないものとして出す。
                let safari = StorageUsage.allocatedSizeIfReadable(of: locations.inAppSafari)
                let inside = isInside(locations.inAppSafari, container) ? safari ?? 0 : 0
                return .item(Item(category: .inAppSafari, bytes: safari, removableBytes: safari), inside: inside, emojiRows: nil)
            },
            { removable(.discomfortReports, [locations.discomfortReports]) },
            {
                let size = sizes([locations.preferences])
                return .item(Item(category: .settings, bytes: size.total), inside: size.inside, emojiRows: nil)
            },
            {
                let size = sizes(locations.sharedContainer.map { [$0] } ?? [])
                return .item(Item(category: .sharedMedia, bytes: size.total), inside: size.inside, emojiRows: nil)
            },
            { .container(StorageUsage.allocatedSize(of: container)) },
            { .app(StorageUsage.allocatedSize(of: locations.appBundle)) },
        ]
    }

    private static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let folder = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return path.starts(with: folder)
    }
}

/// ストレージの画面の消すボタン。空き容量を増やすためのボタンなので、消してもまた見れば再読み込みするものは、1つのボタンでまとめて消す。
/// 消せない項目は、使う人のデータか、なくなるとアプリが動かないもの。
public enum StorageRemoveTarget: CaseIterable, Hashable, Sendable {
    /// 消しても、また見れば再読み込みするもの。
    case caches
    /// 消すとサイトからログアウトするので、キャッシュと分ける。
    case inAppSafari
    /// 開発のための仕組みで、消すと戻らないので、キャッシュと分ける。
    case discomfortReports

    public var categories: [StorageBreakdown.Category] {
        switch self {
        case .caches: [.mediaFiles, .mediaPrefetch, .emojis, .networkCache, .temporaryFiles]
        case .inAppSafari: [.inAppSafari]
        case .discomfortReports: [.discomfortReports]
        }
    }

    public var name: String {
        switch self {
        case .caches: String(localized: "キャッシュ", bundle: .module)
        case .inAppSafari: StorageBreakdown.Category.inAppSafari.title
        case .discomfortReports: StorageBreakdown.Category.discomfortReports.title
        }
    }

    public var removeTitle: String { String(localized: "\(name)を消去", bundle: .module, comment: "消すボタンの名前。") }

    public var confirmationTitle: String { String(localized: "\(name)を消去しますか？", bundle: .module, comment: "消去前の確認アラートのタイトル。") }

    public var confirmationMessage: String? {
        switch self {
        case .caches: nil
        case .inAppSafari: String(localized: "ウェブサイトからはログアウトされます。", bundle: .module, comment: "消去前の確認アラートのメッセージ。確認なしで消去するボタンではnil。")
        case .discomfortReports: String(localized: "この操作は取り消せません。", bundle: .module, comment: "消去前の確認アラートのメッセージ。確認なしで消去するボタンではnil。")
        }
    }

    /// 消せるものがあるか。測っている途中の項目があればfalse。計測できない項目が1つでもあれば、消せるものがあるかもしれないのでtrue。
    public func canRemove(in breakdown: StorageBreakdown) -> Bool {
        let items = categories.map { breakdown.item($0) }
        guard items.allSatisfy({ $0 != nil }) else { return false }
        return items.contains { $0?.removableBytes != 0 }
    }

    /// `breakdown`の画面に出すボタン。内訳に出さない項目（`StorageBreakdown.shownCategories`）だけを消すボタンは出さない。
    public static func shown(in breakdown: StorageBreakdown) -> [StorageRemoveTarget] {
        let shown = breakdown.shownCategories
        return allCases.filter { target in target.categories.allSatisfy(shown.contains) }
    }
}

extension StorageBreakdown {
    public static let dataHeader = String(localized: "書類とデータ", bundle: .module, comment: "内訳のセクションの見出し。")
    public static let totalTitle = String(localized: "合計", bundle: .module, comment: "内訳の合計の行の名前。")
    public static let unmeasuredFooter = String(localized: "“不明”の項目は合計に入っていません。", bundle: .module, comment: "測れなかった項目があるときに、内訳のセクションの下に出す説明。")
    public static let unmeasuredValue = String(localized: "不明", bundle: .module, comment: "測れなかった大きさの値。")
    public static let mediaCacheTitle = String(localized: "メディアのキャッシュ", bundle: .module, comment: "表示済みとプリフェッチを合わせた、メディアのキャッシュの名前。合計の行の下に、表示済みとプリフェッチの2段に分けて並べる（docs/image-loading.md）。")
    public static let appTitle = String(localized: "アプリ本体", bundle: .module, comment: "アプリ本体の大きさの行の名前。")
}

extension StorageBreakdown.Category {
    /// 内訳と消すボタンに出すか。違和感レポートは開発のための仕組みなので、残っているときだけ出す。測れなかったときは、残っているかもしれないので出す。
    public func isShown(bytes: Int64?) -> Bool {
        self != .discomfortReports || bytes != 0
    }

    public var emptyTitle: String { String(localized: "\(title)はありません", bundle: .module, comment: "この項目の中身を並べる画面で、中身がないときに出す文。") }

    public var title: String {
        switch self {
        case .mediaFiles: String(localized: "表示済みのメディア", bundle: .module, comment: "項目の名前。")
        case .mediaPrefetch: String(localized: "先読みしたメディア", bundle: .module, comment: "項目の名前。")
        case .emojis: String(localized: "絵文字", bundle: .module, comment: "項目の名前。")
        case .networkCache: String(localized: "通信のキャッシュ", bundle: .module, comment: "項目の名前。")
        case .temporaryFiles: String(localized: "一時ファイル", bundle: .module, comment: "項目の名前。")
        case .inAppSafari: String(localized: "アプリ内のSafariのデータ", bundle: .module, comment: "項目の名前。")
        case .discomfortReports: String(localized: "違和感レポート", bundle: .module, comment: "項目の名前。")
        case .settings: String(localized: "設定", bundle: .module, comment: "項目の名前。")
        case .sharedMedia: String(localized: "共有から受け取り中のメディア", bundle: .module, comment: "項目の名前。")
        case .other: String(localized: "その他", bundle: .module, comment: "項目の名前。")
        }
    }
}
