public import Foundation

/// 「外観」の「投稿」で選ぶ選択肢。既定値はプロパティの初期値に書く。
/// 変更の有無は既定値（`AppearanceChoices()`）と比べ、既定に戻すときは既定値を代入する。項目を並べ直さずに済むよう、1つの値にまとめている。
public struct AppearanceChoices: Codable, Hashable, Sendable {
    public var favouriteSymbol = FavouriteIcon.star.outline
    public var statusTimeStyle: StatusTimeStyle = .relative
    /// 投稿のコンテキストで、ブーストした人の表示名とacctをどう並べるか。
    public var contextNameStyle: StatusNameStyle = .nameOnly
    /// 漢字とかなを描画する字形。投稿に日本語・中国語・韓国語の言語が指定されていれば、そちらを優先する。
    public var glyphLanguage: GlyphLanguage = .automatic
    /// 本文や名前のUnicode絵文字を描画するスタイル。
    public var emojiStyle: EmojiStyle = .system
    /// リンクカードのサムネイルを配置する側（左右）。
    public var linkCardThumbnailSide: LinkCardThumbnailSide = .left
    /// タイムラインの投稿の添付ファイルを、本文の下に並べるか、本文の右に小さく表示するか。
    public var mediaArrangement: MediaArrangement = .belowBody
    /// 本文の右に重ねた写真を傾ける。オフなら、どの写真もまっすぐに配置し、投稿ごとに角度をばらつかせない。
    public var tiltsStackedPhotos = true
    /// 引用およびXの投稿カード内の添付ファイルを、本文の下に並べるか、カード本文の右に小さく表示するか。
    public var embedMediaArrangement: EmbedMediaArrangement = .sameAsPost
    /// リンクカードの最上部にサイト名を表示する。
    public var showsLinkCardSite = true
    /// アバターの縁に細い線を引く。
    public var showsAvatarBorder = true
    /// サムネイルに、代替テキストやGIFなどを示すバッジを表示する。
    public var showsMediaBadges = true
    /// タイムラインの投稿の間に区切り線を引く。
    public var showsSeparators = true
    /// 返信時の投稿コンテキストに、返信先を示すラベルを表示する。
    public var showsReplyLabel = true
    /// 返信と返信先の行のアバターを線でつなぐ。
    public var showsReplyLines = true
    /// リンクカードに画像を表示する。
    public var showsLinkCardImage = true
    /// タイムラインでGIFなどのアニメーションアバターを再生する。オフなら最初のフレームで静止した画像を読み込む。
    /// 未選択の場合はnilで、サーバーの設定に従う（`AppSettings.animatesAvatars`）。
    public var animatesAvatars: Bool?
    /// GIFやAPNGのアニメーションするカスタム絵文字を再生する。オフなら最初のフレームで静止した画像を描画する。
    /// 未選択の場合はnilで、サーバーの設定に従う（`AppSettings.animatesCustomEmojis`）。
    public var animatesCustomEmojis: Bool?
    /// HDR対応ディスプレイではお気に入りとブーストの光を白より明るく描画する。オフならSDRで描画する。
    /// メディアの明るさ設定（`mediaDynamicRange`）はメディア用のため、光はそれに従わせず、ここで個別に設定する。
    public var drawsReactionGlowInHDR = true
    /// お気に入りとブーストの光に、種別を示すアイコンを添えるか。
    public var reactionGlowIcons: ReactionGlowIcons = .none
    /// お気に入りとブーストのどちらか一方のみ行ったときに、その色で全幅を光らせる。オフなら半分だけを光らせる。
    public var reactionGlowFillsWidthWhenAlone = false
    public var reactionGlowLightFavouriteColor: ReactionGlowLightFavouriteColor = .orange
    /// アクションバーの返信・ブースト・お気に入りボタンに件数を表示する。
    public var showsActionBarCounts = true
    /// 公開範囲ごとにアイコンを表示するか。サーバー独自の公開範囲は設定対象外で、常に表示する（`showsVisibilitySymbol(for:)`）。
    public var showsPublicVisibilitySymbol = false
    public var showsUnlistedVisibilitySymbol = true
    public var showsPrivateVisibilitySymbol = true
    public var showsDirectVisibilitySymbol = true
    /// 編集済みマークを文字とアイコンのどちらで描画するか。文字とアイコンの設定値は切り替えても失われないよう別々に保持する。
    public var editedMarkStyle: EditedMarkStyle = .text
    /// 編集済みマークの文字。絵文字も指定できる。空なら非表示と同じ表示にする。
    public var editedMarkText = "*"
    /// 編集済みマークのシンボル名（`UIImage(systemName:)`）。
    public var editedMarkSymbol = "pencil"
    /// テキストごとに、カスタム絵文字を表示するかとアニメーションするカスタム絵文字を再生するかを保持する。キーは`AppearanceText.id`で、既定値から変更したテキストのみを格納する。
    /// 項目は宣言から生成するため、テキストごとのプロパティにはしない（docs/appearance.mdの「テキスト」）。
    public var textCustomEmojis: [String: TextCustomEmojiChoice] = [:]
    /// 添付ファイルを開く前にぼかすか。未選択の場合はnilで、サーバーの設定に従う（`AppSettings.mediaDisplay`）。
    public var mediaDisplay: MediaDisplay?
    /// お気に入りとブーストの光を表示する。
    public var showsReactionGlow = true
    /// スレッドで開いた投稿では、非表示設定のパーツもすべて表示する（`revealingAllParts`）。
    public var revealsAllPartsInThread = true

    public init() {}

    /// テキストのカスタム絵文字を表示するか。表示しない場合はショートコードの文字列も出力しない。
    public subscript(showsCustomEmojis text: String) -> Bool {
        get { textCustomEmojis[text]?.shows ?? true }
        set { update(text) { $0.shows = newValue } }
    }

    /// テキストのアニメーションするカスタム絵文字を再生するか。未選択の場合はnilで、サーバーの設定に従う。`animatesCustomEmojis`は投稿パーツ以外の箇所に適用される。
    public subscript(animatesCustomEmojis text: String) -> Bool? {
        get { textCustomEmojis[text]?.animates }
        set { update(text) { $0.animates = newValue } }
    }

    private mutating func update(_ text: String, _ change: (inout TextCustomEmojiChoice) -> Void) {
        var choice = textCustomEmojis[text] ?? TextCustomEmojiChoice()
        change(&choice)
        textCustomEmojis[text] = choice == TextCustomEmojiChoice() ? nil : choice
    }

    /// 現在の編集済みマーク。
    public var editedMark: EditedMark {
        switch editedMarkStyle {
        case .text: .text(editedMarkText)
        case .symbol: .symbol(editedMarkSymbol)
        }
    }

    /// `visibility`の投稿に公開範囲のアイコンを表示するか。
    /// サーバー独自の公開範囲（Fedibirdの`limited`など）は常に表示する。未知の公開範囲を隠すと、誰に公開されている投稿か誤認する恐れがあるため。
    public func showsVisibilitySymbol(for visibility: Status.Visibility) -> Bool {
        VisibilitySymbolSwitch(visibility).map { self[showsVisibilitySymbol: $0] } ?? true
    }

    /// 選択可能な公開範囲について、アイコンを表示するかのスイッチ。
    public subscript(showsVisibilitySymbol visibility: VisibilitySymbolSwitch) -> Bool {
        get { self[keyPath: visibility.stored] }
        set { self[keyPath: visibility.stored] = newValue }
    }

    /// 引用およびXの投稿カード内で使う配置方法。
    public var resolvedEmbedMediaArrangement: MediaArrangement {
        embedMediaArrangement.resolved(post: mediaArrangement)
    }

    /// 投稿または引用・Xの投稿カードのどちらかで、添付ファイルを本文の右に重ねて表示しているか。重ねた写真のみに適用される選択肢を有効にするかを判定する。
    public var stacksMediaBesideBody: Bool {
        mediaArrangement == .besideBody || resolvedEmbedMediaArrangement == .besideBody
    }

    /// スレッドで開いた投稿で、非表示のパーツをすべて表示するときの選択肢。パーツ自体の有無はレイアウトで決まるため、スレッドで開いた投稿は標準レイアウトで組む（docs/post-layout.md）。
    /// パーツ内部のスイッチ（サイト名を表示、件数を表示など）は表示されるパーツ内の設定なので変更しない。ブーストした人の表記の「表示しない」のみ、投稿コンテキストのテキストパーツを表示するため既定の表記に戻す。
    public var revealingAllParts: Self {
        var revealed = self
        if revealed.contextNameStyle == .none {
            revealed.contextNameStyle = Self().contextNameStyle
        }
        return revealed
    }

    /// 保存したJSONから読み込む。保存データにない項目は既定値を使う（項目を追加しても既存の保存値を失わないため）。
    /// 読み込めない値（名称変更された選択肢など）がある項目のみ既定値に戻し、ほかの項目は保存された値を維持する。
    public init(stored data: Data?) {
        let fallback = Self()
        guard let data,
              let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var merged = Self.dictionary(of: fallback)
        else {
            self = fallback
            return
        }
        let base = merged
        merged.merge(saved) { $1 }
        if let choices = Self.decode(merged) {
            self = choices
            return
        }
        var kept = base
        // 既定値がnilの項目は既定値のJSONに含まれないため、読み込む項目はプロパティ名で判定する。
        let fields = Set(Mirror(reflecting: fallback).children.compactMap(\.label))
        for (key, value) in saved where fields.contains(key) {
            var trial = kept
            trial[key] = value
            if Self.decode(trial) != nil {
                kept = trial
            }
        }
        self = Self.decode(kept) ?? fallback
    }

    /// 保存用のJSONデータ。
    public var storedData: Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    private static func dictionary(of choices: Self) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: choices.storedData)) as? [String: Any]
    }

    private static func decode(_ dictionary: [String: Any]) -> Self? {
        guard let data = try? JSONSerialization.data(withJSONObject: dictionary) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

/// テキストごとのカスタム絵文字設定。
public struct TextCustomEmojiChoice: Codable, Hashable, Sendable {
    public var shows = true
    public var animates: Bool?

    public init() {}
}

/// 公開範囲アイコンの表示可否を選択できる公開範囲。サーバー独自の公開範囲は選択不可（`AppearanceChoices.showsVisibilitySymbol(for:)`）。
public enum VisibilitySymbolSwitch: CaseIterable, Hashable, Sendable {
    case `public`
    case unlisted
    case `private`
    case direct

    public init?(_ visibility: Status.Visibility) {
        switch visibility {
        case .public: self = .public
        case .unlisted: self = .unlisted
        case .private: self = .private
        case .direct: self = .direct
        case .custom, .unknown: return nil
        }
    }

    public var visibility: Status.Visibility {
        switch self {
        case .public: .public
        case .unlisted: .unlisted
        case .private: .private
        case .direct: .direct
        }
    }

    /// `AppearanceChoices`内の保存先プロパティとフィールド名。
    var stored: WritableKeyPath<AppearanceChoices, Bool> {
        switch self {
        case .public: \.showsPublicVisibilitySymbol
        case .unlisted: \.showsUnlistedVisibilitySymbol
        case .private: \.showsPrivateVisibilitySymbol
        case .direct: \.showsDirectVisibilitySymbol
        }
    }

    var field: String {
        switch self {
        case .public: "showsPublicVisibilitySymbol"
        case .unlisted: "showsUnlistedVisibilitySymbol"
        case .private: "showsPrivateVisibilitySymbol"
        case .direct: "showsDirectVisibilitySymbol"
        }
    }
}

/// 編集済みマークを文字とアイコンのどちらで描画するか。
public enum EditedMarkStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case text
    case symbol
}

/// 編集済みマーク。
public enum EditedMark: Hashable, Sendable {
    /// 文字列。空なら描画しない。
    case text(String)
    /// シンボル名。
    case symbol(String)

    /// 描画対象が空であるか。
    public var isEmpty: Bool {
        switch self {
        case .text(let text): text.isEmpty
        case .symbol(let name): name.isEmpty
        }
    }
}
