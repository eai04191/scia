import Foundation

/// 投稿と通知の行に出す文言。どのUIも同じ文言で出すため、行を描く側では書かない。
/// 通知の文は`NotificationAppearance.phrase`、投票の票数と期限は`PollDisplay.summary`、一覧の空と終わりの文は`TimelineTexts`にある。
public enum PostTexts {
    public static let pinned = String(localized: "固定された投稿", bundle: .module, comment: "固定された投稿の行の上に出すラベル。プロフィールの固定された投稿の棚の見出しにも使う。")

    public static func boosted(by name: String) -> String {
        String(localized: "\(name)がブースト", bundle: .module, comment: "ブーストした人の行の読み上げ。")
    }

    /// 行の高さを測るためだけに組む1行の文字で、画面には出さない。日本語のフォールバックフォントの行の高さも測るため、日本語の文字を入れる。
    /// 訳すときも訳さない。
    public static let lineHeightSample = "あA" // scialint:disable:this unlocalized_text

    public static let readMore = String(localized: "続きを読む", bundle: .module, comment: "長い本文を切ったときに、末尾に出すボタン。")

    public static func readMore(of partTitle: String) -> String {
        String(localized: "\(partTitle)の続きを読む", bundle: .module, comment: "本文のほかの文字（名前、見出しなど）の「続きを読む」の、読み上げの操作の名前。本文の「続きを読む」と見分けるため、部品の名前を添える。")
    }

    public static let contentWarningLabel = String(localized: "注意書き", bundle: .module, comment: "注意書きの読み上げで、注意書きの文の前に読む語。")

    public static func contentWarningToggle(isCollapsed: Bool) -> String {
        isCollapsed ? String(localized: "本文を表示", bundle: .module, comment: "注意書きのボックスの開閉のボタン。") : String(localized: "本文を隠す", bundle: .module, comment: "注意書きのボックスの開閉のボタン。")
    }

    public static func filterWarningToggle(isCollapsed: Bool) -> String {
        isCollapsed ? String(localized: "投稿を表示", bundle: .module, comment: "フィルターの警告のボックスの開閉のボタン。本文だけでなく添付ファイルやリンクカードも隠すため、本文に限らない言い方にする。") : String(localized: "投稿を隠す", bundle: .module, comment: "フィルターの警告のボックスの開閉のボタン。本文だけでなく添付ファイルやリンクカードも隠すため、本文に限らない言い方にする。")
    }

    /// 一部を目立たせて描く文。文を丸ごと持ち、目立たせる範囲を添える。言語で語順が変わっても、描く側は範囲に色を付けるだけで済む。
    public struct EmphasizedText: Equatable, Sendable {
        public let text: String
        /// 目立たせる部分。
        public let emphasis: Range<String.Index>
        /// 並べたアイテムの区切りの範囲。画面では境界線に置き換えて描く。
        public var separators: [Range<String.Index>] = []
    }

    /// フィルターの警告と、フィルターでぼかした添付ファイルに出す文。一致したフィルターの名前を目立たせる。
    public static func filterWarning(titles: [String]) -> EmphasizedText {
        let names = TextLists.items(titles)
        let (prefix, suffix) = TextLists.split { String(localized: "フィルター: \($0)", bundle: .module, comment: "フィルターの警告と、フィルターでぼかした添付ファイルに出す文。一致したフィルターの名前を並べる。") }
        let text = prefix + names.text + suffix
        let offset = prefix.utf16.count
        let separators = names.separators.map { range in
            TextLists.range(
                utf16Offset: offset + names.text.utf16.distance(from: names.text.utf16.startIndex, to: range.lowerBound),
                length: names.text.utf16.distance(from: range.lowerBound, to: range.upperBound),
                in: text
            )
        }
        let emphasis = TextLists.range(utf16Offset: offset, length: names.text.utf16.count, in: text)
        return EmphasizedText(text: text, emphasis: emphasis, separators: separators)
    }

    public static func filterWarningSpoken(titles: [String]) -> String {
        String(localized: "フィルター: \(TextLists.joined(titles))", bundle: .module, comment: "フィルターの警告の読み上げ。")
    }

    public static func ownFilterNote(titles: [String]) -> String {
        let names = titles.map { String(localized: "“\($0)”", bundle: .module, comment: "フィルターに一致したことを示す1行で、フィルターの名前を括る。") }.joined()
        return String(localized: "フィルター\(names)に一致", bundle: .module, comment: "自分の投稿が、自分のフィルターに一致していることを示す1行。")
    }

    public static let mediaCoverHint = String(localized: "タップして表示", bundle: .module, comment: "ぼかした添付ファイルの、理由の下に出す文言。")

    /// ぼかした添付ファイルの読み上げ。
    public static func mediaCoverAccessibilityLabel(_ cover: MediaCover?) -> String {
        TextLists.joined([MediaCover.spokenTitle(of: cover), mediaCoverHint])
    }

    public static func otherAccounts(count: Int) -> String {
        String(localized: "ほか\(count.formatted())人", bundle: .module, comment: "まとめた通知で、最初の人の名前に続けて出す、ほかの人の数。`count`は最初の人を除いた数。")
    }

    public static let quotedPollNote = String(localized: "投票", bundle: .module, comment: "引用元のカードの中で、引用元に投票があることを示す1行。")
    public static let nestedQuoteNote = String(localized: "引用した投稿があります", bundle: .module, comment: "引用元のカードの中で、引用元がさらに引用していることを示す、選択できる1行。")
    public static let quoteNote = String(localized: "引用した投稿", bundle: .module, comment: "お気に入りやブーストの通知で再掲する投稿が、引用のある投稿であることを示す1行。")
    public static let revealQuote = String(localized: "引用元を表示", bundle: .module, comment: "ブロックかミュートしている人の引用元を、選択して開けることを示す文言。理由の下に出す。")
    public static let quoteFiltered = String(localized: "フィルターで隠しました", bundle: .module, comment: "引用元がフィルターの「隠す」に一致したときに、カードの代わりに出す1行。")

    public static func openProfile(name: String) -> String {
        String(localized: "\(name)のプロフィール", bundle: .module, comment: "アバターや名前のタップで開くプロフィールを、VoiceOverで開く操作の名前。")
    }

    /// 読み上げる時刻。アイコンは読まず、編集、翻訳、公開範囲を言葉にして前に付ける。
    /// - Parameter time: 投稿した時刻の読み上げ。
    public static func timeAccessibilityText(_ time: String, isEdited: Bool, isTranslated: Bool, isTranslating: Bool, visibility: VisibilityOption, isLocalOnly: Bool = false) -> String {
        var states: [String] = []
        if visibility.visibility != .public {
            states.append(visibility.title)
        }
        if isLocalOnly {
            states.append(ComposeTexts.localOnly)
        }
        if isTranslated {
            states.append(String(localized: "翻訳済み", bundle: .module, comment: "投稿の時刻の読み上げで、時刻の前に読む状態。"))
        } else if isTranslating {
            states.append(String(localized: "翻訳中", bundle: .module, comment: "投稿の時刻の読み上げで、時刻の前に読む状態。"))
        }
        if isEdited {
            states.append(String(localized: "編集済み", bundle: .module, comment: "投稿の時刻の読み上げで、時刻の前に読む状態。"))
        }
        return TextLists.joined(states + [time])
    }

    public static func hiddenMediaCount(_ count: Int) -> String {
        String(localized: "ほか\(count)件", bundle: .module, comment: "添付ファイルのグリッドで、並べきれずに隠した数の読み上げ。")
    }

    public static let unknownMediaKind = String(localized: "メディア", bundle: .module, comment: "添付ファイルの読み上げで、種類が分からないときの名前。")

    /// - Parameter title: ページのタイトル。タイトルがURLのときはnilにして読まない。
    public static func linkCardAccessibilityLabel(title: String?, site: String?) -> String {
        [String(localized: "リンク", bundle: .module, comment: "リンクカードの読み上げ。空の部分は読まない。"), title, site].compactMap(\.self).filter { !$0.isEmpty }.joinedAsTextList
    }

    public static let revealSensitiveLinkImage = String(localized: "閲覧注意の画像を表示", bundle: .module, comment: "リンクカードの閲覧注意でぼかした画像を、VoiceOverで表示する操作の名前。")
    public static let openLinkImage = String(localized: "画像を開く", bundle: .module, comment: "リンクカードの画像を、VoiceOverで開く操作の名前。")
    public static let openXPost = String(localized: "Xの投稿を開く", bundle: .module, comment: "Xの投稿のカードを、VoiceOverで開く操作の名前。")
    public static let openQuotedPost = String(localized: "引用元の投稿を開く", bundle: .module, comment: "引用元のカードを、VoiceOverで開く操作の名前。")

    public static let actionBar = String(localized: "アクションバー", bundle: .module, comment: "アクションバーのグループの読み上げ。")

    public static func actionBarButtonValue(isOn: Bool, count: Int?) -> String {
        [isOn ? String(localized: "済み", bundle: .module, comment: "アクションバーのボタンの、状態と数の読み上げ。どちらもなければ空。") : nil, count.map { String(localized: "\($0.formatted())件", bundle: .module, comment: "アクションバーのボタンの、状態と数の読み上げ。どちらもなければ空。") }].compactMap(\.self).joinedAsTextList
    }

    /// お気に入りやブーストで光っている投稿の、名前や本文に続けて読む状態。どちらもしていなければnil。
    public static func reactionGlowAccessibilityText(isReblogged: Bool, isFavourited: Bool) -> String? {
        let parts = [isReblogged ? String(localized: "ブースト済み", bundle: .module) : nil, isFavourited ? String(localized: "お気に入り済み", bundle: .module) : nil].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joinedAsTextList
    }

    public static func reactionAccessibilityLabel(name: String, count: Int) -> String {
        String(localized: "\(name) \(count.formatted())件", bundle: .module, comment: "絵文字のリアクションのボタンの読み上げ。")
    }

    public static let ownReaction = String(localized: "リアクション済み", bundle: .module, comment: "自分がしたリアクションのボタンの、状態の読み上げ。")
    public static let addReaction = String(localized: "リアクションを追加", bundle: .module, comment: "リアクションを足すボタンの読み上げ。")

    public static func notificationRequestCount(_ count: Int) -> String {
        String(localized: "通知\(count.formatted())件", bundle: .module, comment: "保留中の通知の行で、保留している通知の件数。")
    }

    public static let openGroupAccounts = String(localized: "通知を送った人のリスト", bundle: .module, comment: "まとめた通知の行の「ほかN人」を、VoiceOverで開く操作の名前。")

    /// 通知の行の、誰が何をしたかの文。文を丸ごと持ち、名前、ほかの人の数、付けた絵文字の範囲を添える。
    /// 描く側は、名前と絵文字をカスタム絵文字の画像で、ほかの人の数を名前と同じ色で描き、ほかの部分を言い回しの色で描く。
    public struct NotificationHeader: Equatable, Sendable {
        public let text: String
        /// 操作した人の名前。種類の文が名前を含まない通知（投票の終了）ではnil。
        public let name: Range<String.Index>?
        /// まとめた通知の「ほかN人」。まとめていなければnil。
        public let otherAccounts: Range<String.Index>?
        /// 絵文字のリアクションで付けた絵文字。
        public let reactionEmoji: Range<String.Index>?
    }

    /// 通知の行の、誰が何をしたかの文。
    /// - Parameter otherAccountCount: まとめた通知で、最初の人を除いた数。まとめていなければnil。
    /// - Parameter reactionEmoji: 絵文字のリアクションの通知で、付けた絵文字を書いた文字（カスタム絵文字はショートコード）。nilなら種類の文で書く。
    public static func notificationHeader(
        _ appearance: NotificationAppearance,
        name: String,
        otherAccountCount: Int?,
        reactionEmoji: String?
    ) -> NotificationHeader {
        let (text, ranges) = TextLists.fill([name, otherAccountCount.map(otherAccounts(count:)) ?? "", reactionEmoji ?? ""]) { slots in
            let actor = otherAccountCount == nil ? slots[0] : String(localized: "\(slots[0])と\(slots[1])", bundle: .module, comment: "まとめた通知で、最初の人の名前のあとに、ほかの人の数を並べる。")
            return if reactionEmoji == nil {
                appearance.phrase.text(name: actor)
            } else {
                String(localized: "\(actor)が\(slots[2])でリアクションしました", bundle: .module)
            }
        }
        return NotificationHeader(text: text, name: ranges[0], otherAccounts: ranges[1], reactionEmoji: ranges[2])
    }

    /// 投票のボタンと、選択肢のない投票に出す文言。
    public enum Poll {
        public static let vote = String(localized: "投票", bundle: .module)
        public static let reveal = String(localized: "結果を見る", bundle: .module)
        public static let returnToVoting = String(localized: "投票に戻る", bundle: .module)
        public static let refresh = String(localized: "更新", bundle: .module)
        public static let empty = String(localized: "選択肢がありません", bundle: .module)
        public static let ownVote = String(localized: "投票済み", bundle: .module, comment: "自分が票を入れた選択肢の読み上げ。")
    }
}

extension ReplyLabel {
    public var title: String {
        switch self {
        case .continuation: String(localized: "続き", bundle: .module, comment: "返信のラベルの文言。")
        case .toMe: String(localized: "自分への返信", bundle: .module, comment: "返信のラベルの文言。")
        case .toAccount(let acct): String(localized: "@\(acct)への返信", bundle: .module, comment: "返信のラベルの文言。")
        case .unknownAccount: String(localized: "返信", bundle: .module, comment: "返信のラベルの文言。")
        }
    }
}

extension QuoteDisplay.Reason {
    public var title: String {
        switch self {
        case .pending: String(localized: "承認待ちの引用です", bundle: .module, comment: "引用元を出せない理由の文言。")
        case .withdrawn: String(localized: "引用元の投稿者が引用を取り消しました", bundle: .module, comment: "引用元を出せない理由の文言。")
        case .deleted: String(localized: "引用元の投稿は削除されました", bundle: .module, comment: "引用元を出せない理由の文言。")
        case .unauthorized: String(localized: "引用元の投稿を表示できません", bundle: .module, comment: "引用元を出せない理由の文言。")
        case .blockedAccount: String(localized: "ブロックしている人の投稿です", bundle: .module, comment: "引用元を出せない理由の文言。")
        case .blockedDomain: String(localized: "ブロックしているドメインの人の投稿です", bundle: .module, comment: "引用元を出せない理由の文言。")
        case .mutedAccount: String(localized: "ミュートしている人の投稿です", bundle: .module, comment: "引用元を出せない理由の文言。")
        }
    }
}

extension MediaCover {
    public static func title(of cover: MediaCover?) -> String {
        switch cover {
        case .hidden: String(localized: "非表示", bundle: .module, comment: "ぼかしている理由。フィルターの名前を並べるところは、画面では`PostTexts.filterWarning`の区切りの範囲を境界線に置き換えて描く。使う人が隠した投稿に「閲覧注意」と出すと、投稿者が付けたように読めるため、文言を分ける。フィルターでぼかした投稿は、どのフィルターに一致したかを出す。")
        case .filtered(let titles): PostTexts.filterWarning(titles: titles).text
        case .sensitive, nil: String(localized: "閲覧注意", bundle: .module, comment: "ぼかしている理由。フィルターの名前を並べるところは、画面では`PostTexts.filterWarning`の区切りの範囲を境界線に置き換えて描く。使う人が隠した投稿に「閲覧注意」と出すと、投稿者が付けたように読めるため、文言を分ける。フィルターでぼかした投稿は、どのフィルターに一致したかを出す。")
        }
    }

    /// ぼかしている理由の読み上げ。
    public static func spokenTitle(of cover: MediaCover?) -> String {
        switch cover {
        case .filtered(let titles): PostTexts.filterWarningSpoken(titles: titles)
        case .hidden, .sensitive, nil: title(of: cover)
        }
    }
}
