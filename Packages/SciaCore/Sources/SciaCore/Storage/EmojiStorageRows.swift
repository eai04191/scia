public import Foundation

/// 設定のストレージ画面「絵文字」セクションに並べる行。
public struct EmojiStorageRow: Sendable, Equatable {
    public enum Kind: Sendable, Hashable {
        /// ログイン中のサーバー（端末に`api/v1/custom_emojis`のレスポンスをキャッシュしているサーバー）のホスト名。
        case server(String)
        /// Unicode絵文字の画像キャッシュ。
        case unicode
        /// いずれのサーバーのレスポンスにもURLが含まれない画像（他サーバーのユーザーの絵文字画像や、置換前の旧画像）。
        case otherServers
    }

    public let kind: Kind
    public let bytes: Int64

    public init(kind: Kind, bytes: Int64) {
        self.kind = kind
        self.bytes = bytes
    }
}

/// 「絵文字」セクション各行のデータサイズを集計するための入力データ。
public struct EmojiStorageSources: Sendable {
    public var lists: [StoredEmojiList]
    /// ディレクトリA・Bに保存された画像サイズを、フォルダ名（`MediaFileCache.folderName(for:)`）で引く辞書。
    public var listedSizes: [String: Int]
    public var othersSizes: [String: Int]
    /// 絵文字ピッカー用サムネイルのURLごとのファイルサイズ。
    public var thumbnailSizes: [URL: Int]
    /// サイズ超過でアニメーション再生できない元画像の記録（URL一覧とファイルサイズ）。
    public var oversizedURLs: Set<URL>
    public var oversizedBytes: Int64
    public var unicodeBytes: Int64

    public init(
        lists: [StoredEmojiList],
        listedSizes: [String: Int],
        othersSizes: [String: Int],
        thumbnailSizes: [URL: Int],
        oversizedURLs: Set<URL>,
        oversizedBytes: Int64,
        unicodeBytes: Int64
    ) {
        self.lists = lists
        self.listedSizes = listedSizes
        self.othersSizes = othersSizes
        self.thumbnailSizes = thumbnailSizes
        self.oversizedURLs = oversizedURLs
        self.oversizedBytes = oversizedBytes
        self.unicodeBytes = unicodeBytes
    }
}

extension EmojiStorageRow.Kind {
    public var title: String {
        switch self {
        case .server(let server): server
        case .unicode: String(localized: "Unicodeの絵文字", bundle: .module, comment: "行の表示タイトル。「Unicodeの絵文字」はライセンス画面の表記に合わせる（親項目が「絵文字」のため、「絵文字」だけでは区別できないため）。")
        case .otherServers: String(localized: "ほかのサーバーの絵文字", bundle: .module, comment: "行の表示タイトル。「Unicodeの絵文字」はライセンス画面の表記に合わせる（親項目が「絵文字」のため、「絵文字」だけでは区別できないため）。")
        }
    }
}

extension EmojiStorageRow {
    /// ストレージ使用量の行を集計する。分類は保存場所（A/B）ではなくURLで決定する（docs/animated-custom-emoji.mdの「設定のストレージでの出し方」）。
    /// 空き容量不足の端末では自サーバーの絵文字画像もBに保存されるが、それもサーバー行として集計する。保存場所で分類すると、
    /// 自サーバーの絵文字が「ほかのサーバーの絵文字」行に合算されてしまい名称と矛盾するため。
    /// 2つのサーバーのレスポンスに同一URLが含まれている場合は、両方の行に加算する（各行が「そのサーバーの絵文字が使用している容量」として正しい値になるため）。
    public static func rows(_ sources: EmojiStorageSources) -> [EmojiStorageRow] {
        var listedAnywhere = Set<URL>()
        var rows: [EmojiStorageRow] = sources.lists.map { list in
            let urls = Set(list.emojis.flatMap { [$0.url, $0.staticUrl] })
            listedAnywhere.formUnion(urls)
            var bytes = list.fileBytes
            for url in urls {
                let name = MediaFileCache.folderName(for: url)
                bytes += Int64((sources.listedSizes[name] ?? 0) + (sources.othersSizes[name] ?? 0) + (sources.thumbnailSizes[url] ?? 0))
            }
            // 記録は数KBの単一ファイルのため、該当絵文字を含むサーバーの行にファイル全体のサイズを加算する。
            if !urls.isDisjoint(with: sources.oversizedURLs) {
                bytes += sources.oversizedBytes
            }
            return EmojiStorageRow(kind: .server(list.server), bytes: bytes)
        }
        rows.append(EmojiStorageRow(kind: .unicode, bytes: sources.unicodeBytes))
        let listedNames = Set(listedAnywhere.map(MediaFileCache.folderName(for:)))
        let others = sources.othersSizes.reduce(Int64(0)) { $0 + (listedNames.contains($1.key) ? 0 : Int64($1.value)) }
        rows.append(EmojiStorageRow(kind: .otherServers, bytes: others))
        return rows
    }
}
