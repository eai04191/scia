/// 「外観」の「投稿」「外観」の「通知」「外観」の「引用」の、部品が表示するテキスト。決まりはdocs/appearance.mdの「テキスト」にある。
/// 部品はテキストごとに、名前、既定の大きさと太さ、入りうる絵文字を宣言するだけにし、項目（大きさ、太さ、絵文字の倍率、カスタム絵文字の倍率、
/// カスタム絵文字を表示、カスタム絵文字のアニメーション）は宣言から作る。
public struct AppearanceText: Sendable, Hashable, Identifiable {
    /// テキストに入りうる絵文字。
    public enum Emojis: Sendable, Hashable {
        /// アプリが作る文字（時刻、編集済みの“*”など）。
        case none
        /// 外部のデータの文字のうち、サーバーが絵文字の一覧を一緒に返さないもの（ハンドル、リンクカード、フィルターの名前など）。
        case unicode
        /// サーバーが絵文字の一覧を一緒に返すもの（投稿、アカウント、投票、お知らせ）。
        case custom
    }

    /// 保存の名前の頭。
    public let id: String
    /// テキストの名前。部品が複数のテキストを持つときのセクションの見出しと、画面の外（プリセットの比較など）で項目の名前の頭に付ける。
    public let name: String
    public let emojis: Emojis
    public let size: AppearanceValue
    public let weight: AppearanceValue
    public let emojiScale: AppearanceValue?
    public let customEmojiScale: AppearanceValue?
    /// 大きさと太さの項目を触っているときに見本で示す場所。
    public let highlight: AppearanceHighlight
    /// 絵文字の項目を触っているときに見本で示す場所。
    public let emojiHighlight: AppearanceHighlight
    public let customEmojiHighlight: AppearanceHighlight
    /// カスタム絵文字を表示するかのスイッチを持つか。カスタム絵文字の入るテキストで、絵文字が中身そのもののもの（絵文字のリアクション）だけが持たない。
    public let hasShowsCustomEmojisSwitch: Bool
    /// 漢字とかなが入りうるか。入らない文字（アプリが作る文字と、英数字だけのハンドル）は、漢字の字形の項目を読まない（docs/appearance.mdの「設定の画面の作り方」）。
    public let mayContainCJK: Bool

    /// - Parameter isBody: 投稿の本文。大きさを、iPhoneの文字サイズが標準のときの大きさとの差で持つ。ほかの文字は本文との差で持つ。
    init(
        id: String, name: String, size: Double = 0, isBody: Bool = false, weight: TextWeight = .regular, emojis: Emojis,
        highlight: AppearanceHighlight, emojiHighlight: AppearanceHighlight? = nil, customEmojiHighlight: AppearanceHighlight? = nil, hasShowsCustomEmojisSwitch: Bool = true,
        isLatinOnly: Bool = false
    ) {
        self.hasShowsCustomEmojisSwitch = hasShowsCustomEmojisSwitch
        mayContainCJK = emojis != .none && !isLatinOnly
        self.id = id
        self.name = name
        self.emojis = emojis
        self.highlight = highlight
        self.emojiHighlight = emojiHighlight ?? highlight
        self.customEmojiHighlight = customEmojiHighlight ?? highlight
        self.size = AppearanceValue(
            id: "text.\(id).size", title: "大きさ", range: isBody ? -14...57 : -40...40, step: 1, defaultValue: size, unit: isBody ? .bodyTextOffset : .textOffset
        )
        self.weight = AppearanceValue(
            id: "text.\(id).weight", title: "太さ", range: 0...Double(TextWeight.black.rawValue), step: 1, defaultValue: Double(weight.rawValue), unit: .fontWeight,
            namedValues: AppearanceValue.NamedValues(TextWeight.allCases.map { .init(Double($0.rawValue), $0.title) }, customValueTitle: nil)
        )
        // 0にすると書体の大きさが0ptになり、書体の標準の大きさで描かれるため、絵文字の倍率は下限を0より上にする。
        emojiScale = emojis == .none ? nil : AppearanceValue(id: "text.\(id).emojiScale", title: "絵文字の倍率", range: 0.5...4, step: 0.1, defaultValue: 1, unit: .ratio)
        customEmojiScale = emojis == .custom ? AppearanceValue(id: "text.\(id).customEmojiScale", title: "カスタム絵文字の倍率", range: 0...4, step: 0.1, defaultValue: 1, unit: .ratio) : nil
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// 「文字」のセクションの項目。
    public var textValues: [AppearanceValue] { [size, weight] }
    /// 「絵文字」のセクションの数値の項目。
    public var emojiValues: [AppearanceValue] { [emojiScale, customEmojiScale].compactMap(\.self) }
    /// 「絵文字」のセクションの選択肢。カスタム絵文字が入りうるテキストだけが持つ。
    public var emojiChoices: [AppearanceChoice] {
        guard emojis == .custom else { return [] }
        return (hasShowsCustomEmojisSwitch ? [.showsTextCustomEmojis(id)] : []) + [.animatesTextCustomEmojis(id)]
    }
    public var values: [AppearanceValue] { textValues + emojiValues }

    /// 画面の外で出す、項目の名前。テキストの名前を頭に付ける。
    public func qualifiedTitle(_ title: String) -> String {
        "\(name)の\(title)"
    }
}

/// 部品が持つテキストの宣言。既定は今の表示のままにし、ほかの項目を借りていた絵文字の項目は、借りていた項目の既定値（倍率1、表示、アカウント設定に従う）にする。
public enum AppearanceTexts {
    // MARK: 投稿

    public static let body = AppearanceText(
        id: "body", name: "本文", isBody: true, emojis: .custom, highlight: .part(.bodyText),
        emojiHighlight: .firstOf([.part(.unicodeEmojis), .part(.bodyText)]), customEmojiHighlight: .firstOf([.part(.customEmojis), .part(.bodyText)])
    )
    /// 名前の行の、太字で描く部分。名前の表記によって、名前かハンドルになる。
    public static let name = AppearanceText(
        id: "name", name: "名前", weight: .semibold, emojis: .custom, highlight: .part(.namePrimary),
        emojiHighlight: .firstOf([.part(.nameUnicodeEmojis), .part(.nameRow)]), customEmojiHighlight: .firstOf([.part(.nameCustomEmojis), .part(.nameRow)])
    )
    /// 名前の行で、太字の後ろに添える部分。
    public static let handle = AppearanceText(id: "handle", name: "ハンドル", emojis: .unicode, highlight: .firstPart([.nameSecondary, .nameRow]), isLatinOnly: true)
    public static let time = AppearanceText(id: "time", name: "時刻", emojis: .none, highlight: .firstOf([.part(.time), .part(.timeSlot)]))
    public static let edited = AppearanceText(id: "edited", name: "編集済みのアイコン", emojis: .none, highlight: .firstOf([.part(.editedMark), .part(.timeSlot)]))
    /// 投稿のコンテキストの、ブーストした人の名前。
    public static let contextName = AppearanceText(id: "contextName", name: "1つ目の名前", emojis: .custom, highlight: .part(.contextText))
    /// 投稿のコンテキストで、ブーストした人の名前の後ろに添える部分。
    public static let contextSecondary = AppearanceText(
        id: "contextSecondary", name: "2つ目の名前", emojis: .custom, highlight: .firstPart([.contextSecondary, .contextLine])
    )
    /// 投稿のコンテキストの、返信先と固定された投稿を示すラベル。返信先の名前が入る。
    public static let contextLabel = AppearanceText(
        id: "contextLabel", name: "返信と固定のラベル", emojis: .custom, highlight: .firstOf([.part(.replyLabel), .part(.replyLabelSlot)])
    )
    /// 注意書きのボックスの注意書き。
    public static let spoiler = AppearanceText(id: "spoiler", name: "注意書き", emojis: .custom, highlight: .part(.spoilerText))
    public static let spoilerButton = AppearanceText(id: "spoilerButton", name: "開くボタン", size: -2, weight: .semibold, emojis: .none, highlight: .part(.spoilerButton))
    /// 部品「注意書きの文字」。
    public static let spoilerText = AppearanceText(id: "spoilerText", name: "注意書き", emojis: .custom, highlight: .part(.placedSpoilerText))
    /// フィルターの警告。フィルターの名前が入る。
    public static let filterWarning = AppearanceText(id: "filterWarning", name: "警告", emojis: .unicode, highlight: .part(.filterWarning))
    public static let filterWarningButton = AppearanceText(id: "filterWarningButton", name: "開くボタン", size: -2, weight: .semibold, emojis: .none, highlight: .part(.filterWarningButton))
    public static let linkCardTitle = AppearanceText(id: "linkCardTitle", name: "タイトル", weight: .semibold, emojis: .unicode, highlight: .part(.cardTitle))
    public static let linkCardDetail = AppearanceText(id: "linkCardDetail", name: "サイト名と説明", size: -3, emojis: .unicode, highlight: .firstOf([.part(.cardDetail), .part(.card)]))
    public static let pollOption = AppearanceText(id: "pollOption", name: "選択肢", emojis: .custom, highlight: .part(.pollOptions))
    /// 投票の票数や締め切りと、その横のボタン。
    public static let pollFooter = AppearanceText(id: "pollFooter", name: "票数と締め切り", size: -2, emojis: .none, highlight: .part(.pollSummary))
    /// 絵文字のリアクションのボタンの、絵文字と数。
    /// 絵文字がボタンの中身なので、カスタム絵文字を表示するかのスイッチは持たない。
    public static let reaction = AppearanceText(id: "reaction", name: "絵文字と数", emojis: .custom, highlight: .part(.reactionChips), hasShowsCustomEmojisSwitch: false)
    /// 自分の投稿が自分のフィルターに一致したことを示す、本文の下の注記。フィルターの名前が入る。
    /// アクションバーの、返信、ブースト、お気に入りの件数。
    public static let actionBarCounts = AppearanceText(id: "actionBarCounts", name: "件数", emojis: .none, highlight: .firstOf([.part(.actionBarCounts), .part(.actionBar)]))
    public static let filterNote = AppearanceText(id: "filterNote", name: "注記", size: -2, emojis: .unicode, highlight: .part(.filterNote))

    // MARK: 引用とXの投稿のカード

    public static let quoteName = AppearanceText(id: "quoteName", name: "名前", weight: .semibold, emojis: .custom, highlight: .part(.xPostName))
    public static let quoteHandle = AppearanceText(id: "quoteHandle", name: "ハンドル", emojis: .unicode, highlight: .firstOf([.part(.xPostHandle), .part(.xPostName)]), isLatinOnly: true)
    public static let quoteBody = AppearanceText(id: "quoteBody", name: "本文", emojis: .custom, highlight: .part(.xPostBody))

    // MARK: 通知

    /// 誰が何をしたかの行。名前と、絵文字のリアクションの通知の文に出るリアクションの絵文字が入る。
    public static let notificationHeader = AppearanceText(id: "notificationHeader", name: "誰が何をしたかの行", size: 2, emojis: .custom, highlight: .part(.notificationHeader))
    /// フォローなどの、誰が何をしたかの行だけの通知で、行の下に添えるハンドル。
    public static let notificationAccount = AppearanceText(id: "notificationAccount", name: "ハンドル", emojis: .unicode, highlight: .part(.notificationAccount), isLatinOnly: true)
    /// お気に入りやブーストで再掲する投稿の本文と注意書き。
    public static let notificationQuotedBody = AppearanceText(id: "notificationQuotedBody", name: "本文", emojis: .custom, highlight: .part(.quotedBodyText))
    /// 引用のある投稿を再掲するときに、カードの代わりに一番下に置く1行。
    public static let notificationQuotedNote = AppearanceText(id: "notificationQuotedNote", name: "引用のある投稿を示す行", size: -2, emojis: .none, highlight: .part(.quotedNote))
    /// メンションなどの投稿として出す通知の、誰が何をしたかを示すコンテキスト。
    public static let notificationContext = AppearanceText(id: "notificationContext", name: "コンテキスト", emojis: .custom, highlight: .part(.contextLine))

    /// 「外観」の「投稿」と「外観」の「引用」のテキスト。
    public static let post: [AppearanceText] = [
        body, name, handle, time, edited, contextName, contextSecondary, contextLabel, spoiler, spoilerButton, spoilerText, filterWarning, filterWarningButton,
        linkCardTitle, linkCardDetail, pollOption, pollFooter, reaction, actionBarCounts, filterNote, quoteName, quoteHandle, quoteBody,
    ]
    /// 「外観」の「通知」のテキスト。
    public static let notification: [AppearanceText] = [notificationHeader, notificationAccount, notificationQuotedBody, notificationQuotedNote, notificationContext]
    public static let all: [AppearanceText] = post + notification

    private static let byID: [String: AppearanceText] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    private static let byValueID: [AppearanceValue.ID: AppearanceText] = Dictionary(uniqueKeysWithValues: all.flatMap { text in text.values.map { ($0.id, text) } })

    public static func text(id: String) -> AppearanceText? { byID[id] }

    /// 項目を作ったテキスト。テキストの項目でなければnil。
    public static func text(of value: AppearanceValue) -> AppearanceText? { byValueID[value.id] }

    /// テキストの項目が見本で示す場所。テキストの項目でなければnil。
    /// 本文の大きさは、ほかのどの文字の大きさの基準でもあるので（docs/appearance.mdの「文字の大きさ」）、すべてのテキストの場所を示す。
    static func highlight(of value: AppearanceValue) -> AppearanceHighlight? {
        if value == body.size { return .union(all.map(\.highlight)) }
        guard let text = text(of: value) else { return nil }
        return switch value {
        case text.emojiScale: text.emojiHighlight
        case text.customEmojiScale: text.customEmojiHighlight
        default: text.highlight
        }
    }
}

/// テキストの絵文字の設定の今の値。
public struct TextEmojiSettings: Sendable, Equatable {
    /// カスタム絵文字の高さの、絵文字の標準の大きさ（絵文字を文字の大きさのまま描いたときの絵の高さ）に対する割合。
    public var customScale: Double
    /// カスタム絵文字でない絵文字の絵の高さの、標準の大きさに対する割合。
    public var unicodeScale: Double
    /// カスタム絵文字を出すか。出さなければ、ショートコードの文字も出さない。
    public var showsCustom: Bool
    /// アニメーションするカスタム絵文字を動かすか。
    public var animatesCustom: Bool
}
