import SciaCore
import UIKit

/// 投稿欄のカスタム絵文字のパレット（`EmojiPaletteView`）の状態。
/// 選択しても何も起きない。シートに載せたときの見え方、引き上げたときや検索欄にキーボードを出したときの並び、投稿欄のバーとの重なりは、実物で確かめる。
/// 背景はシートが描くので、ここでは白い背景に置く。
enum EmojiPaletteCatalog {
    @MainActor
    static func states() -> [CatalogState] {
        let colors: [UIColor] = [.systemPink, .systemBlue, .systemGreen, .systemOrange, .systemPurple, .systemTeal]
        let emojis = (0 ..< 40).map { index in
            let url = CatalogFixtures.imageURL(width: 64, height: 64, color: colors[index % colors.count], label: "\(index)") ?? URL(filePath: "/")
            let category: String? = switch index {
            case 0 ..< 14: nil
            case 14 ..< 24: "動物"
            default: "とても長いカテゴリーの名前で、見出しに収まらないときに末尾が切れることを確かめる"
            }
            return ServerEmoji(shortcode: "emoji_\(index)", url: url, staticUrl: url, category: category)
        }
        let standard = StandardEmojiCatalog.groups
        let sections = EmojiPalette.sections(emojis: emojis, standardGroups: standard, recentKeys: ["emoji_3", "🐈", "emoji_20", "👍", "emoji_30"], recentLimit: 24)
        let failure = CompletionModel.failure(for: MastodonAPIError(statusCode: 502, message: "Bad Gateway"))
        // カスタム絵文字のリストがまだないときは、最近使ったもののうちUnicodeの絵文字だけが並ぶ。
        let withoutCustom = EmojiPalette.sections(emojis: [], standardGroups: standard, recentKeys: ["emoji_3", "🐈", "emoji_20", "👍"], recentLimit: 24)
        // 個人セットには、ピッカーに出さないカスタム絵文字、肌の色を付けたUnicodeの絵文字、横長の絵文字も入る。
        let wideURL = CatalogFixtures.imageURL(width: 256, height: 64, color: .systemIndigo, label: "4:1") ?? URL(filePath: "/")
        let personal = PersonalEmojiSet(categories: [
            .init(id: "unicode-first", name: "見出しがUnicodeの絵文字", heading: .emoji(.standard(StandardEmoji(emoji: "👍🏽", name: "サムズアップ", keywords: [], version: ""))), entries: [
                .init(emoji: .standard(StandardEmoji(emoji: "👍🏽", name: "サムズアップ", keywords: [], version: ""))),
                .init(emoji: .custom(emojis[3])),
                .init(emoji: .custom(ServerEmoji(shortcode: "personal_wide", url: wideURL, staticUrl: wideURL, aspectRatio: 4))),
                .init(emoji: .standard(StandardEmoji(emoji: "🐈", name: "ネコ", keywords: [], version: ""))),
            ]),
            .init(id: "custom-first", name: "見出しがカスタム絵文字", heading: .emoji(.custom(emojis[20])), entries: [.init(emoji: .custom(emojis[20])), .init(emoji: .standard(StandardEmoji(emoji: "🧑🏻‍💻", name: "技術者", keywords: [], version: "")))]),
            .init(id: "text", name: "見出しが名前の先頭の1文字", entries: [.init(emoji: .custom(emojis[5]))]),
        ])
        return [
            CatalogState(title: "個人セット（最近使ったもののあと、サーバーのカスタム絵文字の前。見出しは絵文字か名前の先頭の1文字）") {
                palette(.sections(EmojiPalette.sections(emojis: emojis, personal: personal, standardGroups: standard, recentKeys: ["emoji_3", "👍🏽"], recentLimit: 24), customStatus: nil))
            },
            CatalogState(title: "横長と縦長のカスタム絵文字（Fedibirdが返す縦横比で、マスを横に足す）") { palette(.sections(EmojiPalette.sections(emojis: shapedEmojis(), standardGroups: [], recentKeys: [], recentLimit: 0), customStatus: nil)) },
            CatalogState(title: "最近使ったもの（カスタム絵文字とUnicodeの絵文字）、カテゴリーのないもの、長い名前のカテゴリー") { palette(.sections(sections, customStatus: nil)) },
            CatalogState(title: "最近使ったものがない") { palette(.sections(EmojiPalette.sections(emojis: emojis, standardGroups: standard, recentKeys: [], recentLimit: 24), customStatus: nil)) },
            CatalogState(title: "サーバーにカスタム絵文字がなく、Unicodeの絵文字だけ") { palette(.sections(EmojiPalette.sections(emojis: [], standardGroups: standard, recentKeys: [], recentLimit: 24), customStatus: nil)) },
            CatalogState(title: "カスタム絵文字のリストを読んでいる（Unicodeの絵文字は並ぶ）") { palette(.sections(withoutCustom, customStatus: .loading)) },
            CatalogState(title: "カスタム絵文字のリストを読めなかった（タップすると再読み込みする）") { palette(.sections(withoutCustom, customStatus: .failed(failure))) },
            CatalogState(title: "並べる絵文字がない") { palette(.sections([], customStatus: nil)) },
            CatalogState(title: "検索の結果（カスタム絵文字）") { palette(.searchResults(Array(emojis.prefix(12)).map(PaletteEmoji.custom), customStatus: nil), query: "emoji") },
            CatalogState(title: "検索の結果（日本語で探したUnicodeの絵文字）") {
                palette(.searchResults(EmojiPalette.searchResults(matching: "ねこ", emojis: emojis, standardGroups: standard, limit: 200), customStatus: nil), query: "ねこ")
            },
            CatalogState(title: "カスタム絵文字のリストを読めないまま探した") {
                palette(.searchResults(EmojiPalette.searchResults(matching: "ねこ", emojis: [], standardGroups: standard, limit: 200), customStatus: .failed(failure)), query: "ねこ")
            },
            CatalogState(title: "検索で見つからない") { palette(.searchResults([], customStatus: nil), query: "nothing") },
        ]
    }

    /// Fedibirdにある縦横比の幅を並べる。四角のあいだに混ぜたものと、横長だけのカテゴリー。
    /// 縦横比の分からない横長の画像（Mastodonのサーバー）は、1マスに縮小して描く。
    private static func shapedEmojis() -> [ServerEmoji] {
        let mixed: [Double] = [1, 1.5, 1, 2, 1, 0.4, 1, 4, 3, 1]
        let words: [Double] = [5.6, 2.5, 8, 4, 17, 3.2, 6.5, 2.4, 4.6]
        let shapes = mixed.map { ($0, nil as String?, true) } + words.map { ($0, "単語（横長）", true) } + [(4, "大きさを返さないサーバー", false)]
        return shapes.enumerated().map { index, shape in
            let (ratio, category, knowsSize) = shape
            let height = 64.0
            let label = ratio == 1 ? "\(index)" : "\(ratio.formatted()):1"
            let url = CatalogFixtures.imageURL(width: Int(height * ratio), height: Int(height), color: [.systemPink, .systemBlue, .systemGreen, .systemOrange][index % 4], label: label) ?? URL(filePath: "/")
            return ServerEmoji(shortcode: "shape_\(String(format: "%02d", index))", url: url, staticUrl: url, category: category, aspectRatio: knowsSize ? ratio : nil)
        }
    }

    @MainActor
    private static func palette(_ content: EmojiPaletteView.Content, query: String = "") -> UIView {
        let palette = EmojiPaletteView(emojiImages: AppDependencies.emojiImages)
        palette.searchField.text = query
        palette.backgroundColor = .systemBackground
        palette.setContent(content)
        return CatalogBackdrop.image(palette) { backdrop, palette in
            [
                palette.topAnchor.constraint(equalTo: backdrop.topAnchor, constant: 24),
                palette.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
                palette.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
                palette.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
                // メディアを選ぶシートの決めた高さ（336pt）から、画面の下のセーフエリアの分を引いた高さ。
                palette.heightAnchor.constraint(equalToConstant: 302),
            ]
        }
    }
}
