import Foundation
import Testing
import SciaTesting
@testable import SciaCore

@Suite(.scratch)
@MainActor
struct EmojiPaletteTests {
    /// アプリに入れたデータのグループは、どれもキーから見出しを引ける。見出しのないグループが入ると、データを読めず空になる。
    @Test func bundledGroupsHaveTitles() {
        #expect(!StandardEmojiCatalog.groups.isEmpty)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(StandardEmojiGroup.self, from: Data(#"{"key":"Component","emojis":[]}"#.utf8)) }
    }

    private func emoji(_ shortcode: String, category: String? = nil, visible: Bool = true, aliases: [String] = []) throws -> ServerEmoji {
        let url = try #require(URL(string: "https://example.social/emoji/\(shortcode).png"))
        return ServerEmoji(shortcode: shortcode, url: url, staticUrl: url, visibleInPicker: visible, category: category, aliases: aliases)
    }

    private func makeDefaults() throws -> UserDefaults {
        let defaults = TestScratch.defaults("EmojiPaletteTests")
        return defaults
    }

    // MARK: - セクション

    /// 最近使ったもの、カテゴリーのないもの、カテゴリーの名前の順に並べる。最近使ったもの以外の中は、Mastodonのweb UIと同じく、ショートコードを小文字にそろえて比べた順。
    @Test func ordersSections() throws {
        let emojis = [
            try emoji("zebra", category: "animals"),
            try emoji("blobcat"),
            try emoji("apple", category: "Food"),
            try emoji("Ant", category: "animals"),
            try emoji("aaa"),
            try emoji("Blob"),
        ]
        let sections = EmojiPalette.sections(emojis: emojis, standardGroups: [], recentKeys: ["blobcat", "apple"], recentLimit: 10)
        #expect(sections.map(\.kind) == [.recent, .uncategorized, .category("animals"), .category("Food")])
        #expect(sections.map { $0.emojis.map(\.recentKey) } == [["blobcat", "apple"], ["aaa", "Blob", "blobcat"], ["Ant", "zebra"], ["apple"]])
    }

    /// ピッカーに出さない絵文字と、サーバーからなくなった最近の絵文字は出さない。空のセクションは作らない。
    @Test func dropsHiddenAndRemovedEmojis() throws {
        let emojis = [try emoji("shown"), try emoji("hidden", visible: false)]
        let sections = EmojiPalette.sections(emojis: emojis, standardGroups: [], recentKeys: ["removed", "hidden"], recentLimit: 10)
        #expect(sections.map(\.kind) == [.uncategorized])
        #expect(sections.first?.emojis.map(\.recentKey) == ["shown"])
    }

    /// 個人セットのカテゴリーは、最近使ったもののあと、サーバーのカスタム絵文字の前に、サーバーが返す順で並べる。空のカテゴリーは作らない。
    /// ピッカーに出さないカスタム絵文字と、Unicodeの絵文字のリストにない絵文字も、個人セットにあれば並べ、最近使ったものにも出す。
    @Test func placesPersonalSetAfterRecent() throws {
        let groups = [StandardEmojiGroup(key: .animalsAndNature, emojis: [standard("🐈", "ネコ", ["猫"])])]
        let hidden = try emoji("hidden", visible: false)
        let personal = PersonalEmojiSet(categories: [
            .init(id: "b", name: "同じ名前", entries: [.init(emoji: .standard(StandardEmoji(emoji: "👍🏽", name: "サムズアップ", keywords: [], version: ""))), .init(emoji: .custom(hidden))]),
            .init(id: "empty", name: "空", entries: []),
            .init(id: "a", name: "同じ名前", entries: [.init(emoji: .standard(StandardEmoji(emoji: "🐈", name: "ねこ", keywords: [], version: ""))), .init(emoji: .custom(try emoji("shown")))]),
        ])
        let sections = EmojiPalette.sections(emojis: [try emoji("shown"), hidden], personal: personal, standardGroups: groups, recentKeys: ["hidden", "👍🏽", "🐈"], recentLimit: 10)
        #expect(sections.map(\.kind) == [.recent, .personal(id: "b", name: "同じ名前"), .personal(id: "a", name: "同じ名前"), .uncategorized, .standard(.animalsAndNature)])
        #expect(sections.map { $0.emojis.map(\.recentKey) } == [["hidden", "👍🏽", "🐈"], ["👍🏽", "hidden"], ["🐈", "shown"], ["shown"], ["🐈"]])
        // Unicodeの絵文字のリストにある絵文字は、どのセクションでも同じものにする。
        #expect(sections[2].emojis.first == sections[4].emojis.first)
        #expect(sections[0].emojis.last == sections[4].emojis.first)
    }

    /// 個人セットのカスタム絵文字は、同じショートコードがサーバーのリストにあっても、個人セットの応答の画像で並べる。
    @Test func keepsPersonalSetImageOfCustomEmoji() throws {
        let fresh = ServerEmoji(shortcode: "blobcat", url: try #require(URL(string: "https://example.social/emoji/new.png")), staticUrl: try #require(URL(string: "https://example.social/emoji/new.png")))
        let personal = PersonalEmojiSet(categories: [.init(id: "a", name: "a", entries: [.init(emoji: .custom(fresh))])])
        let sections = EmojiPalette.sections(emojis: [try emoji("blobcat")], personal: personal, standardGroups: [], recentKeys: ["blobcat"], recentLimit: 10)
        #expect(sections.map(\.kind) == [.recent, .personal(id: "a", name: "a"), .uncategorized])
        // 最近使ったものにも、個人セットの画像で出す。
        #expect(sections[0].emojis == [.custom(fresh)])
        #expect(sections[1].emojis == [.custom(fresh)])
    }

    /// 個人セットのカテゴリーの見出しを、セクションに渡す。見出しのUnicodeの絵文字は、セクションの中と同じく、Unicodeの絵文字のリストのものにそろえる。
    @Test func passesPersonalSetHeadingToSection() throws {
        let groups = [StandardEmojiGroup(key: .animalsAndNature, emojis: [standard("🐈", "ネコ", ["猫"])])]
        let cat = PaletteEmoji.standard(StandardEmoji(emoji: "🐈", name: "ねこ", keywords: [], version: ""))
        let personal = PersonalEmojiSet(categories: [
            .init(id: "a", name: "絵文字", heading: .emoji(cat), entries: [.init(emoji: .custom(try emoji("shown"))), .init(emoji: cat)]),
            .init(id: "b", name: "文字", heading: .text("文"), entries: [.init(emoji: cat)]),
        ])
        let sections = EmojiPalette.sections(emojis: [], personal: personal, standardGroups: groups, recentKeys: [], recentLimit: 10)
        #expect(sections.map(\.heading) == [.emoji(sections[2].emojis[0]), .text("文"), nil])
    }

    /// 検索では、個人セットの絵文字を、サーバーが返す検索語（読みや別名）でも見つけ、先に並べる。ほかの結果と重複させない。
    @Test func searchesPersonalSetByServerTerms() throws {
        let personal = PersonalEmojiSet(categories: [
            .init(id: "a", name: "a", entries: [
                .init(emoji: .custom(try emoji("wide_emoji")), searchTerms: ["wide_emoji", "よこなが"]),
                .init(emoji: .custom(try emoji("blobcat")), searchTerms: ["blobcat", "ねこ"]),
            ]),
        ])
        let emojis = [try emoji("blobcat"), try emoji("blobdog")]
        #expect(EmojiPalette.searchResults(matching: "よこ", emojis: emojis, personal: personal, standardGroups: [], limit: 10).map(\.recentKey) == ["wide_emoji"])
        #expect(EmojiPalette.searchResults(matching: "ヨコナガ", emojis: emojis, personal: personal, standardGroups: [], limit: 10).map(\.recentKey) == ["wide_emoji"])
        #expect(EmojiPalette.searchResults(matching: "ＢＬＯＢ", emojis: emojis, personal: personal, standardGroups: [], limit: 10).map(\.recentKey) == ["blobcat", "blobdog"])
    }

    @Test func limitsRecentEmojis() throws {
        let emojis = try ["a1", "a2", "a3"].map { try emoji($0) }
        let sections = EmojiPalette.sections(emojis: emojis, standardGroups: [], recentKeys: ["a3", "a1", "a2"], recentLimit: 2)
        #expect(sections.first?.emojis.map(\.recentKey) == ["a3", "a1"])
    }

    // MARK: - 最近使った絵文字

    /// 使い直したものは先頭へ移し、起動し直しても保存されている。
    @Test func recordsMostRecentFirst() throws {
        let defaults = try makeDefaults()
        let instance = try #require(URL(string: "https://example.social"))
        let recent = RecentEmojis(defaults: defaults, instance: instance)
        recent.record("a1")
        recent.record("a2")
        recent.record("a1")
        #expect(RecentEmojis(defaults: defaults, instance: instance).keys == ["a1", "a2"])
    }

    /// 同じサーバーを2つのウィンドウで開いていても、片方で選んだものを、もう片方で選んだときに消さない。
    @Test func sharesHistoryAcrossWindows() throws {
        let defaults = try makeDefaults()
        let instance = try #require(URL(string: "https://example.social"))
        let first = RecentEmojis(defaults: defaults, instance: instance)
        let second = RecentEmojis(defaults: defaults, instance: instance)
        first.record("blobcat")
        #expect(second.keys == ["blobcat"])
        second.record("partyparrot")
        #expect(RecentEmojis(defaults: defaults, instance: instance).keys == ["partyparrot", "blobcat"])
    }

    @Test func keepsServersApart() throws {
        let defaults = try makeDefaults()
        RecentEmojis(defaults: defaults, instance: try #require(URL(string: "https://example.social"))).record("a1")
        #expect(RecentEmojis(defaults: defaults, instance: try #require(URL(string: "https://other.example"))).keys.isEmpty)
    }

    @Test func forgetsBeyondCapacity() throws {
        let recent = RecentEmojis(defaults: try makeDefaults(), instance: try #require(URL(string: "https://example.social")))
        for index in 0 ..< RecentEmojis.capacity + 5 {
            recent.record("e\(index)")
        }
        #expect(recent.keys.count == RecentEmojis.capacity)
        #expect(recent.keys.first == "e\(RecentEmojis.capacity + 4)")
    }

    // MARK: - 入れる

    private func insert(_ marked: String) -> String {
        let parts = marked.components(separatedBy: "|")
        let text = parts.joined()
        let cursor = parts[0].utf16.count
        let insertion = CompletionTokenizer.insertion(of: ":blob:", at: cursor ..< cursor, in: text)
        var utf16 = Array(text.utf16)
        utf16.replaceSubrange(insertion.range, with: Array(insertion.text.utf16))
        utf16.insert(contentsOf: Array("|".utf16), at: insertion.cursor)
        return String(decoding: utf16, as: UTF16.self)
    }

    /// 空白、行頭、記号の後ろにはそのまま入れ、英数字、日本語、`:`の後ろには空白を挟む。後ろには空白を足して続けて入れられるようにする。
    @Test func insertsWithSpacesTheServerNeeds() {
        #expect(insert("|") == ":blob: |")
        #expect(insert("hi |") == "hi :blob: |")
        #expect(insert("a\n|") == "a\n:blob: |")
        #expect(insert("（|") == "（:blob: |")
        #expect(insert("hi|") == "hi :blob: |")
        #expect(insert("ねこ|") == "ねこ :blob: |")
        #expect(insert(":a:|") == ":a: :blob: |")
    }

    /// 後ろに空白があれば足さず、空白の後ろへカーソルを置く。後ろに文が続けば空白で区切る。
    @Test func insertsBeforeFollowingText() {
        #expect(insert("| です") == ":blob: |です")
        #expect(insert("|です") == ":blob: |です")
    }

    @Test func replacesSelection() {
        let insertion = CompletionTokenizer.insertion(of: ":blob:", at: 3 ..< 6, in: "hi abc")
        #expect(insertion.range == 3 ..< 6)
        #expect(insertion.text == ":blob: ")
    }

    // MARK: - 消す

    @Test func deletesWholeShortcode() {
        let text = "hi :blob: "
        let end = text.utf16.count
        #expect(CompletionTokenizer.emojiDeletionRange(before: end ..< end, in: text) == 3 ..< end)
        #expect(CompletionTokenizer.emojiDeletionRange(before: 9 ..< 9, in: text) == 3 ..< 9)
        #expect(CompletionTokenizer.emojiDeletionRange(before: 6 ..< 6, in: ":blob:") == 0 ..< 6)
    }

    /// 絵文字でない場合や範囲選択している場合は、通常どおり削除する。
    @Test func fallsBackToCharacterDeletion() {
        #expect(CompletionTokenizer.emojiDeletionRange(before: 5 ..< 5, in: "hello") == nil)
        #expect(CompletionTokenizer.emojiDeletionRange(before: 0 ..< 6, in: ":blob:") == nil)
        #expect(CompletionTokenizer.emojiDeletionRange(before: 3 ..< 3, in: ":a:") == nil)
        #expect(CompletionTokenizer.emojiDeletionRange(before: 7 ..< 7, in: "time 1:") == nil)
    }

    // MARK: - Unicodeの絵文字

    private func standard(_ emoji: String, _ name: String, _ keywords: [String]) -> StandardEmoji {
        StandardEmoji(emoji: emoji, name: name, keywords: keywords, version: "1.0")
    }

    /// アプリに同梱した絵文字のリストを読み込め、グループごとに並ぶ。
    @Test func loadsBundledStandardEmoji() throws {
        let groups = StandardEmojiCatalog.groups
        #expect(groups.map(\.title) == ["顔と感情", "人と体", "動物と自然", "食べ物と飲み物", "旅行と場所", "活動", "物", "記号", "旗"])
        #expect(groups.first?.emojis.first?.emoji == "😀")
        #expect(groups.flatMap(\.emojis).count > 1500)
    }

    /// Unicodeの絵文字は、カスタム絵文字の後ろにグループごとに並べ、最近使ったものにも入る。
    @Test func appendsStandardGroupsAfterCustomEmojis() throws {
        let groups = [StandardEmojiGroup(key: .animalsAndNature, emojis: [standard("🐈", "ネコ", ["猫"])])]
        let sections = EmojiPalette.sections(emojis: [try emoji("blobcat")], standardGroups: groups, recentKeys: ["🐈", "blobcat"], recentLimit: 10)
        #expect(sections.map(\.kind) == [.recent, .uncategorized, .standard(.animalsAndNature)])
        #expect(sections.first?.emojis.map(\.recentKey) == ["🐈", "blobcat"])
    }

    /// ひらがなとカタカナ、全角と半角、大文字と小文字を区別せずに、名前と一致、キーワードと一致、キーワードの前方一致、キーワードの部分一致の順に並べる。
    @Test func searchesStandardEmojiByKeywords() {
        let groups = [StandardEmojiGroup(key: .animalsAndNature, emojis: [
            standard("🐱", "ネコの顔", ["顔", "ネコ"]),
            standard("🐈", "ネコ", ["猫", "ペット"]),
            standard("🐈‍⬛", "黒猫", ["ブラックキャット", "black cat"]),
            standard("🐶", "イヌの顔", ["dog"]),
        ])]
        #expect(StandardEmojiSearch.candidates(matching: "ねこ", in: groups, limit: 10).map(\.emoji) == ["🐈", "🐱"])
        #expect(StandardEmojiSearch.candidates(matching: "猫", in: groups, limit: 10).map(\.emoji) == ["🐈", "🐈‍⬛"])
        #expect(StandardEmojiSearch.candidates(matching: "ＣＡＴ", in: groups, limit: 10).map(\.emoji) == ["🐈‍⬛"])
        #expect(StandardEmojiSearch.candidates(matching: "  ", in: groups, limit: 10).isEmpty)
    }

    /// 英語は単語の先頭だけで探し、単語の途中には一致させない。
    @Test func englishQueryMatchesWordPrefixesOnly() {
        let groups = [StandardEmojiGroup(key: .objects, emojis: [
            standard("🎓", "卒業帽", ["education", "graduation"]),
            standard("🐈", "ネコ", ["cat", "pet"]),
            standard("🐈‍⬛", "黒猫", ["black cat"]),
        ])]
        #expect(StandardEmojiSearch.candidates(matching: "cat", in: groups, limit: 10).map(\.emoji) == ["🐈", "🐈‍⬛"])
    }

    /// 英語の名前と短縮名はキーワードより先に並べ、前方一致したものは一致した語の短い順にする。
    @Test func ranksNamesBeforeKeywords() {
        let groups = [StandardEmojiGroup(key: .symbols, emojis: [
            StandardEmoji(emoji: "🥰", name: "ハートの笑顔", englishName: "smiling face with hearts", keywords: ["heart"], version: "1.0"),
            StandardEmoji(emoji: "❤️", name: "赤いハート", englishName: "red heart", keywords: ["love"], shortcodes: ["heart"], version: "1.0"),
            StandardEmoji(emoji: "💌", name: "ラブレター", englishName: "love letter", keywords: ["heartfelt"], version: "1.0"),
            StandardEmoji(emoji: "💗", name: "ドキドキハート", englishName: "growing heart", keywords: ["hearts"], version: "1.0"),
        ])]
        #expect(StandardEmojiSearch.candidates(matching: "heart", in: groups, limit: 10).map(\.emoji) == ["❤️", "🥰", "💗", "💌"])
        #expect(StandardEmojiSearch.candidates(matching: "hea", in: groups, limit: 10).map(\.emoji) == ["❤️", "💗", "🥰", "💌"])
    }

    /// 補完の検索語には空白を入力できないため、英語は名前とキーワードの単語を空白なしでつなげて入力しても探せる。`_`は単語の区切りとして読み飛ばす。
    /// CLDRの英語キーワードは「New York」を`new`と`york`のように単語に分けて持つため、単語はキーワードをまたいでつなげる。
    @Test func englishQueryMatchesJoinedWords() {
        let groups = [StandardEmojiGroup(key: .travelAndPlaces, emojis: [
            StandardEmoji(emoji: "🗽", name: "自由の女神", englishName: "Statue of Liberty", keywords: ["new", "york", "liberty"], version: "0.6"),
            StandardEmoji(emoji: "🎡", name: "観覧車", englishName: "ferris wheel", keywords: ["park", "wheel"], version: "0.6"),
        ])]
        let search = { (query: String) in StandardEmojiSearch.candidates(matching: query, in: groups, limit: 10).map(\.emoji) }
        #expect(search("newy") == ["🗽"])
        #expect(search("newyork") == ["🗽"])
        #expect(search("new_y") == ["🗽"])
        #expect(search("statueofli") == ["🗽"])
        #expect(search("ferriswh") == ["🎡"])
        #expect(search("newx").isEmpty)
        #expect(search("ewy").isEmpty)
        #expect(search("_").isEmpty)
    }

    /// 単語をつなげた一致は、名前やキーワードが前方一致するものより後に並べる。
    @Test func ranksJoinedWordsAfterPrefixes() {
        let groups = [StandardEmojiGroup(key: .travelAndPlaces, emojis: [
            StandardEmoji(emoji: "🗽", name: "自由の女神", englishName: "Statue of Liberty", keywords: ["new", "york"], version: "0.6"),
            StandardEmoji(emoji: "🎍", name: "門松", englishName: "pine decoration", keywords: ["newyear"], version: "0.6"),
        ])]
        #expect(StandardEmojiSearch.candidates(matching: "newy", in: groups, limit: 10).map(\.emoji) == ["🎍", "🗽"])
    }

    /// 補完では、単語をつなげて一致したUnicodeの絵文字を、部分一致するカスタム絵文字より後に並べる。
    @Test func completionPutsJoinedWordsLast() throws {
        let groups = [StandardEmojiGroup(key: .animalsAndNature, emojis: [
            StandardEmoji(emoji: "🐱", name: "ネコの顔", englishName: "cat face", keywords: ["cat"], version: "0.6"),
        ])]
        let custom = [try emoji("blobcatface"), try emoji("catfish")]
        let results = EmojiCompletion.candidates(matching: "catf", custom: custom, standard: groups, limit: 10)
        #expect(results.map(\.completion) == [":catfish:", ":blobcatface:", "🐱"])
    }

    /// アプリに同梱した絵文字のリストで、補完の上位数件の中に名前どおりの絵文字が来る。短縮名でも探せる。
    @Test func ranksBundledStandardEmojiByName() {
        let first = { (query: String) in StandardEmojiSearch.candidates(matching: query, in: StandardEmojiCatalog.groups, limit: 5).map(\.emoji) }
        #expect(first("fire").first == "🔥")
        #expect(first("heart").first == "❤️")
        #expect(first("+1").first == "👍")
        #expect(first("thumbsup").first == "👍")
        #expect(first("-1").first == "👎")
        #expect(first("cat").contains("🐈"))
        #expect(first("ねこ").contains("🐈"))
        #expect(first("newy").contains("🗽"))
        #expect(first("ferriswh").contains("🎡"))
    }

    /// アプリに同梱した絵文字のリストで、日本語のキーワードから探せる。
    @Test func searchesBundledStandardEmojiInJapanese() {
        let results = StandardEmojiSearch.candidates(matching: "ねこ", in: StandardEmojiCatalog.groups, limit: 20).map(\.emoji)
        #expect(results.contains("🐈"))
        #expect(StandardEmojiSearch.candidates(matching: "恐竜", in: StandardEmojiCatalog.groups, limit: 20).map(\.emoji).contains("🦖"))
    }

    /// 検索の結果は、カスタム絵文字の一致を先に、Unicodeの絵文字の一致を後に並べる。
    @Test func searchResultsPutCustomEmojisFirst() throws {
        let groups = [StandardEmojiGroup(key: .animalsAndNature, emojis: [standard("🐈", "ネコ", ["cat"])])]
        let results = EmojiPalette.searchResults(matching: "cat", emojis: [try emoji("blobcat")], standardGroups: groups, limit: 10)
        #expect(results.map(\.recentKey) == ["blobcat", "🐈"])
    }

    /// 日本語の入力のまま全角の英字で打っても、カスタム絵文字をショートコードで探せる。
    @Test func searchResultsFindCustomEmojisByFullwidthQuery() throws {
        let results = EmojiPalette.searchResults(matching: "ｂｌｏｂ", emojis: [try emoji("blobcat")], standardGroups: [], limit: 10)
        #expect(results.map(\.recentKey) == ["blobcat"])
    }

    /// Fedibirdのエイリアスでもカスタム絵文字を探せる。ひらがなとカタカナ、全角と半角は区別しない。ピッカーに出さない絵文字は出さない。
    @Test func searchResultsFindCustomEmojisByAlias() throws {
        let emojis = [
            try emoji("kuu_tukaremasita", aliases: ["くぅー疲れましたw", "くぅーつかれました"]),
            try emoji("hidden_kuu", visible: false, aliases: ["くぅー"]),
            try emoji("friday", aliases: ["13nichinokinyoubi"]),
        ]
        let search = { (query: String) in EmojiPalette.searchResults(matching: query, emojis: emojis, standardGroups: [], limit: 10).map(\.recentKey) }
        #expect(search("クゥーツカレ") == ["kuu_tukaremasita"])
        #expect(search("疲れ") == ["kuu_tukaremasita"])
        #expect(search("ｎｉｃｈｉ") == ["friday"])
    }

    /// 補完では、エイリアスで一致した絵文字を、同じ一致度でショートコードが一致した絵文字のすぐ後に並べる。
    /// 前方一致は名前と一致するUnicodeの絵文字より後、部分一致のみのものは、部分一致するカスタム絵文字の後でUnicodeの絵文字より前。
    @Test func completionPutsAliasMatchesAfterShortcodeMatches() throws {
        let groups = [StandardEmojiGroup(key: .animalsAndNature, emojis: [
            standard("🐈", "ねこ", []),
            standard("🐱", "ネコの顔", ["こねこ"]),
        ])]
        let custom = [
            try emoji("kuro", aliases: ["nekoclub", "ねこです"]),
            try emoji("neko"),
            try emoji("kitten", aliases: ["koneko", "こねこ"]),
            try emoji("nekomimi"),
            try emoji("blobneko"),
        ]
        let results = EmojiCompletion.candidates(matching: "neko", custom: custom, standard: groups, limit: 10)
        #expect(results.map(\.completion) == [":neko:", ":nekomimi:", ":kuro:", ":blobneko:", ":kitten:"])
        let japanese = EmojiCompletion.candidates(matching: "ねこ", custom: custom, standard: groups, limit: 10)
        #expect(japanese.map(\.completion) == ["🐈", ":kuro:", "🐱", ":kitten:"])
    }

    /// エイリアスで一致した補完候補には、一致したエイリアスを添える。前方一致するエイリアスを、部分一致のみのエイリアスより優先して選ぶ。
    /// ショートコードで一致したものは、エイリアスにも一致していても添えない。
    @Test func completionCarriesMatchedAlias() throws {
        let kuu = try emoji("kuu_tukaremasita", aliases: ["ほむら", "くぅー疲れましたw", "くぅーつかれました"])
        let tired = try emoji("tired", aliases: ["もうくぅー"])
        let kuuShortcode = try emoji("kuu", aliases: ["くぅー"])
        let results = EmojiCompletion.candidates(matching: "クゥー", custom: [kuu, tired], standard: [], limit: 10)
        #expect(results == [.aliasEmoji(kuu, alias: "くぅー疲れましたw"), .aliasEmoji(tired, alias: "もうくぅー")])
        #expect(EmojiCompletion.candidates(matching: "kuu", custom: [kuuShortcode], standard: [], limit: 10) == [.emoji(kuuShortcode)])
    }

    // MARK: - マス

    /// 高さを`minimumHeightFraction`未満に縮小せずに描画できる、最小のマス数を使う。
    /// 余白はマスの高さの15%なので、nマスの枠のアスペクト比は(n − 0.3) / 0.7。高さの6割まで縮小してよいなら、1マスで1.67:1まで、2マスで4.05:1まで、3マスで6.43:1まで入る。
    @Test(arguments: [
        (1.0, 1), (1.6, 1), (1.7, 2), (4.0, 2), (4.1, 3), (6.4, 3),
    ])
    func spanFitsHeight(aspectRatio: Double, expected: Int) {
        #expect(EmojiPaletteGrid.span(aspectRatio: aspectRatio, maxSpan: 3, minimumHeightFraction: 0.6) == expected)
    }

    /// 上限のマス数に入りきらない横長の絵文字は、上限のマス数に縮小して描画する。縦長とアスペクト比が不明なものは1マス。
    @Test func spanIsLimited() {
        #expect(EmojiPaletteGrid.span(aspectRatio: 17, maxSpan: 3, minimumHeightFraction: 0.6) == 3)
        #expect(EmojiPaletteGrid.span(aspectRatio: 17, maxSpan: 1, minimumHeightFraction: 0.6) == 1)
        #expect(EmojiPaletteGrid.span(aspectRatio: 0.4, maxSpan: 3, minimumHeightFraction: 0.6) == 1)
        #expect(EmojiPaletteGrid.span(aspectRatio: nil, maxSpan: 3, minimumHeightFraction: 0.6) == 1)
        #expect(EmojiPaletteGrid.span(aspectRatio: .infinity, maxSpan: 3, minimumHeightFraction: 0.6) == 1)
    }

    /// 左から右、上から下へ詰め、行の残りに入らない絵文字は次の行の先頭に送る。並びの順は変えない。
    @Test func placesSpansInRows() {
        let placements = EmojiPaletteGrid.place(spans: [1, 1, 3, 2, 1, 1], columns: 4)
        #expect(placements == [
            .init(row: 0, column: 0, span: 1),
            .init(row: 0, column: 1, span: 1),
            .init(row: 1, column: 0, span: 3),
            .init(row: 2, column: 0, span: 2),
            .init(row: 2, column: 2, span: 1),
            .init(row: 2, column: 3, span: 1),
        ])
    }

    /// 列数が上限のマス数より少ないときは、列数に合わせて縮小する。
    @Test func placesWideSpanInNarrowRow() {
        #expect(EmojiPaletteGrid.place(spans: [3, 1], columns: 2) == [
            .init(row: 0, column: 0, span: 2),
            .init(row: 1, column: 0, span: 1),
        ])
    }
}
