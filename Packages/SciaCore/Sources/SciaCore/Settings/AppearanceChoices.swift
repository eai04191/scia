public import Foundation

/// 「投稿の見た目」で選ぶ選択肢。既定値はプロパティの初期値に書く。
/// 変わったかは既定の値（`AppearanceChoices()`）と比べ、既定に戻すときは既定の値を入れる。項目を並べ直さずに済むよう、1つの値にまとめている。
public struct AppearanceChoices: Codable, Hashable, Sendable {
    public var statusTimeStyle: StatusTimeStyle = .relative
    /// 前置きで、ブーストした人の表示名とacctをどう並べるか。
    public var contextNameStyle: StatusNameStyle = .nameOnly
    /// 漢字とかなを描く字形。投稿に日本語・中国語・韓国語の言語が付いていれば、そちらを優先する。
    public var glyphLanguage: GlyphLanguage = .automatic
    /// 本文や名前のUnicodeの絵文字を描く絵。
    public var emojiStyle: EmojiStyle = .system
    /// リンクカードのサムネイルを置く端。
    public var linkCardThumbnailSide: LinkCardThumbnailSide = .left
    /// タイムラインの投稿の添付ファイルを、本文の下に並べるか、本文の右に小さく出すか。
    public var mediaArrangement: MediaArrangement = .belowBody
    /// 本文の右に重ねた写真を傾ける。オフなら、どの写真もまっすぐに置き、投稿ごとに角度をばらつかせない。
    public var tiltsStackedPhotos = true
    /// 引用とXの投稿のカードの中の添付ファイルを、本文の下に並べるか、カードの本文の右に小さく出すか。
    public var embedMediaArrangement: EmbedMediaArrangement = .sameAsPost
    /// リンクカードの一番上に、サイト名を出す。
    public var showsLinkCardSite = true
    /// アイコンの縁に細い線を引く。
    public var showsAvatarBorder = true
    /// サムネイルに、代替テキストやGIFなどを示すバッジを出す。
    public var showsMediaBadges = true
    /// タイムラインの投稿と投稿のあいだに区切り線を引く。
    public var showsSeparators = true
    /// 返信の前置きに、返信先を示すラベルを出す。
    public var showsReplyLabel = true
    /// 返信と返信先の行のアイコンを、線でつなぐ。
    public var showsReplyLines = true
    /// リンクカードに画像を出す。
    public var showsLinkCardImage = true
    /// タイムラインで、GIFなどのアニメーションするアイコンを動かす。オフなら最初のコマで止めた版を読む。
    /// 選んでいなければnilで、サーバーの設定に従う（`AppSettings.animatesAvatars`）。
    public var animatesAvatars: Bool?
    /// GIFやAPNGのアニメーションするカスタム絵文字を動かす。オフなら最初のコマで止めた版を描く。
    /// 選んでいなければnilで、サーバーの設定に従う（`AppSettings.animatesCustomEmojis`）。
    public var animatesCustomEmojis: Bool?
    /// お気に入りとブーストの光を、HDRで描ける画面では白より明るく光らせる。オフならSDRで描く。
    /// メディアの明るさの設定（`mediaDynamicRange`）はメディアに対するものなので、光はそれに従わせず、ここで別に選ぶ。
    public var drawsReactionGlowInHDR = true
    /// お気に入りとブーストの光に、何を示すかのアイコンを添えるか。
    public var reactionGlowIcons: ReactionGlowIcons = .none
    /// お気に入りとブーストの片方だけをしたときに、その色で全幅を光らせる。オフなら、その半分だけを光らせる。
    public var reactionGlowFillsWidthWhenAlone = false
    public var reactionGlowLightFavouriteColor: ReactionGlowLightFavouriteColor = .orange
    /// アクションバーの返信、ブースト、お気に入りのボタンに件数を添える。
    public var showsActionBarCounts = true
    /// テキストごとの、カスタム絵文字を出すかと、アニメーションするカスタム絵文字を動かすか。キーは`AppearanceText.id`で、既定から変えたテキストだけを持つ。
    /// 項目は宣言から作るので、テキストごとのプロパティにしない（docs/appearance.mdの「テキスト」）。
    public var textCustomEmojis: [String: TextCustomEmojiChoice] = [:]
    /// 添付ファイルを、開く前にぼかすか。選んでいなければnilで、サーバーの設定に従う（`AppSettings.mediaDisplay`）。
    public var mediaDisplay: MediaDisplay?
    /// お気に入りとブーストの光を出す。
    public var showsReactionGlow = true
    /// スレッドで開いた投稿では、表示しない設定にした部品もすべて出す（`revealingAllParts`）。
    public var revealsAllPartsInThread = true

    public init() {}

    /// テキストのカスタム絵文字を出すか。出さなければ、ショートコードの文字も出さない。
    public subscript(showsCustomEmojis text: String) -> Bool {
        get { textCustomEmojis[text]?.shows ?? true }
        set { update(text) { $0.shows = newValue } }
    }

    /// テキストのアニメーションするカスタム絵文字を動かすか。選んでいなければnilで、サーバーの設定に従う。`animatesCustomEmojis`は、投稿の部品の外に効く。
    public subscript(animatesCustomEmojis text: String) -> Bool? {
        get { textCustomEmojis[text]?.animates }
        set { update(text) { $0.animates = newValue } }
    }

    private mutating func update(_ text: String, _ change: (inout TextCustomEmojiChoice) -> Void) {
        var choice = textCustomEmojis[text] ?? TextCustomEmojiChoice()
        change(&choice)
        textCustomEmojis[text] = choice == TextCustomEmojiChoice() ? nil : choice
    }

    /// 引用とXの投稿のカードの中で使う並べ方。
    public var resolvedEmbedMediaArrangement: MediaArrangement {
        embedMediaArrangement.resolved(post: mediaArrangement)
    }

    /// 投稿か、引用とXの投稿のカードのどちらかで、添付ファイルを本文の右に重ねて出す。重ねた写真にだけ効く選択肢を有効にするかを決める。
    public var stacksMediaBesideBody: Bool {
        mediaArrangement == .besideBody || resolvedEmbedMediaArrangement == .besideBody
    }

    /// 部品の中で表示しない設定にしたものをすべて出す選択肢。「〜を表示」（名前が`shows`で始まる選択肢）をすべてオンにし、ブーストした人の表記の「表示しない」は既定の表記にする。部品そのものはレイアウトで決めるので、スレッドで開いた投稿は標準のレイアウトで組む（docs/post-layout.md）。
    /// 選択肢は名前で選ぶので、「〜を表示」を足せば、ここを変えなくても含まれる。投稿の部品ではない選択肢は`notParts`で除く。
    public var revealingAllParts: Self {
        let fallback = Self()
        guard var dictionary = Self.dictionary(of: self) else { return self }
        for child in Mirror(reflecting: self).children {
            guard let label = child.label, label.hasPrefix("shows"), !Self.notParts.contains(label), child.value is Bool else { continue }
            dictionary[label] = true
        }
        var revealed = Self.decode(dictionary) ?? self
        for text in AppearanceTexts.all where text.emojis == .custom {
            revealed[showsCustomEmojis: text.id] = true
        }
        if revealed.contextNameStyle == .none {
            revealed.contextNameStyle = fallback.contextNameStyle
        }
        return revealed
    }

    /// 名前が`shows`で始まるが、投稿の部品を出すかではない選択肢。区切り線は投稿と投稿のあいだの線で、1件の投稿だけで変えられないため。
    private static let notParts: Set<String> = ["showsSeparators"]

    /// 保存したJSONから読む。保存にない項目は既定値にする。項目を足しても、保存してある値を失わないため。
    /// 読めない値（名前を変えた選択肢など）がある項目は既定値に戻し、ほかの項目は保存した値のまま読む。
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
        // 既定ではnilの項目は既定の値のJSONに出ないので、読む項目はプロパティの名前で決める。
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

    /// 保存するJSON。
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

/// テキストの、カスタム絵文字の選択。
public struct TextCustomEmojiChoice: Codable, Hashable, Sendable {
    public var shows = true
    public var animates: Bool?

    public init() {}
}
