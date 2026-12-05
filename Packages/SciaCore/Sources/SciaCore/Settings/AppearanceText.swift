import Foundation

/// 「外観」の「投稿」「通知」「引用」で各コンポーネントが表示するテキスト。仕様はdocs/appearance.mdの「テキスト」にある。
/// 各コンポーネントはテキストごとに名前、既定の大きさと太さ、入りうる絵文字の種類だけを宣言し、設定項目（大きさ、太さ、絵文字の倍率、カスタム絵文字の倍率、
/// カスタム絵文字を表示、カスタム絵文字のアニメーション）は宣言から生成する。
public struct AppearanceText: Sendable, Hashable, Identifiable {
    /// テキストに入りうる絵文字。
    public enum Emojis: Sendable, Hashable {
        /// アプリが生成するテキスト（時刻、編集済みの“*”など）。
        case none
        /// 外部データのテキストのうち、サーバーが絵文字一覧を一緒に返さないもの（ハンドル、リンクカード、フィルター名など）。
        case unicode
        /// サーバーが絵文字一覧を一緒に返すもの（投稿、アカウント、投票、お知らせ）。
        case custom
    }

    /// 保存キーのプレフィックス。
    public let id: String
    /// テキストの名前。コンポーネントが複数のテキストを持つときのセクション見出しや、画面外（プリセットの比較など）で項目名の先頭に付ける。
    public let name: String
    public let emojis: Emojis
    public let size: AppearanceValue
    public let weight: AppearanceValue
    public let emojiScale: AppearanceValue?
    public let customEmojiScale: AppearanceValue?
    /// 大きさと太さの項目を操作しているときにプレビューでハイライトする場所。
    public let highlight: AppearanceHighlight
    /// 絵文字の項目を操作しているときにプレビューでハイライトする場所。
    public let emojiHighlight: AppearanceHighlight
    public let customEmojiHighlight: AppearanceHighlight
    /// カスタム絵文字を表示するかのスイッチを持つか。カスタム絵文字の入るテキストで、絵文字が中身そのもののもの（絵文字のリアクション）だけが持たない。
    public let hasShowsCustomEmojisSwitch: Bool
    /// 漢字とかなが入りうるか。入らないテキスト（アプリが生成するテキストや英数字のみのハンドル）は、漢字の字形の設定を参照しない（docs/appearance.mdの「設定の画面の作り方」）。
    public let mayContainCJK: Bool

    /// - Parameter isBody: 投稿の本文かどうか。本文はiPhoneの標準文字サイズとの差で持ち、ほかのテキストは本文との差で持つ。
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
            id: "text.\(id).size", title: String(localized: "大きさ", bundle: .module), range: isBody ? -14...57 : -40...40, step: 1, defaultValue: size, unit: isBody ? .bodyTextOffset : .textOffset
        )
        self.weight = AppearanceValue(
            id: "text.\(id).weight", title: String(localized: "太さ", bundle: .module), range: 0...Double(TextWeight.black.rawValue), step: 1, defaultValue: Double(weight.rawValue), unit: .fontWeight,
            namedValues: AppearanceValue.NamedValues(TextWeight.allCases.map { .init(Double($0.rawValue), $0.title) }, customValueTitle: nil)
        )
        // 0にするとフォントサイズが0ptになり、フォントの標準サイズで描画されるため、絵文字の倍率の下限は0より大きくする。
        emojiScale = emojis == .none ? nil : AppearanceValue(id: "text.\(id).emojiScale", title: String(localized: "絵文字の倍率", bundle: .module), range: 0.5...4, step: 0.1, defaultValue: 1, unit: .ratio)
        customEmojiScale = emojis == .custom ? AppearanceValue(id: "text.\(id).customEmojiScale", title: String(localized: "カスタム絵文字の倍率", bundle: .module), range: 0...4, step: 0.1, defaultValue: 1, unit: .ratio) : nil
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

    public func qualifiedTitle(_ title: String) -> String {
        String(localized: "\(name)の\(title)", bundle: .module, comment: "画面外で表示する項目名。テキストの名前を先頭に付ける。")
    }
}

/// コンポーネントが持つテキストの宣言。既定値は現在の表示のままにし、ほかの項目を流用していた絵文字項目は流用元の既定値（倍率1、表示、アカウント設定に従う）にする。
public enum AppearanceTexts {
    // MARK: 投稿

    public static let body = AppearanceText(
        id: "body", name: String(localized: "本文", bundle: .module), isBody: true, emojis: .custom, highlight: .part(.bodyText),
        emojiHighlight: .firstOf([.part(.unicodeEmojis), .part(.bodyText)]), customEmojiHighlight: .firstOf([.part(.customEmojis), .part(.bodyText)])
    )
    /// 名前の行で太字で描画する部分。名前の表記設定によって表示名かハンドルになる。
    public static let name = AppearanceText(
        id: "name", name: String(localized: "名前", bundle: .module), weight: .semibold, emojis: .custom, highlight: .part(.namePrimary),
        emojiHighlight: .firstOf([.part(.nameUnicodeEmojis), .part(.nameRow)]), customEmojiHighlight: .firstOf([.part(.nameCustomEmojis), .part(.nameRow)])
    )
    /// 名前の行で、太字の後ろに添える部分。
    public static let handle = AppearanceText(id: "handle", name: String(localized: "ハンドル", bundle: .module), emojis: .unicode, highlight: .firstPart([.nameSecondary, .nameRow]), isLatinOnly: true)
    public static let time = AppearanceText(id: "time", name: String(localized: "時刻", bundle: .module), emojis: .none, highlight: .firstOf([.part(.time), .part(.timeSlot)]))
    public static let edited = AppearanceText(id: "edited", name: String(localized: "編集済みのアイコン", bundle: .module), emojis: .none, highlight: .firstOf([.part(.editedMark), .part(.timeSlot)]))
    /// 投稿のコンテキストの、ブーストした人の名前。
    public static let contextName = AppearanceText(id: "contextName", name: String(localized: "1つ目の名前", bundle: .module), emojis: .custom, highlight: .part(.contextText))
    /// 投稿のコンテキストで、ブーストした人の名前の後ろに添える部分。
    public static let contextSecondary = AppearanceText(
        id: "contextSecondary", name: String(localized: "2つ目の名前", bundle: .module), emojis: .custom, highlight: .firstPart([.contextSecondary, .contextLine])
    )
    /// 投稿のコンテキストの、返信先と固定された投稿を示すラベル。返信先の名前が入る。
    public static let contextLabel = AppearanceText(
        id: "contextLabel", name: String(localized: "返信と固定のラベル", bundle: .module), emojis: .custom, highlight: .firstOf([.part(.replyLabel), .part(.replyLabelSlot)])
    )
    /// 注意書きのボックスの注意書き。
    public static let spoiler = AppearanceText(id: "spoiler", name: String(localized: "注意書き", bundle: .module), emojis: .custom, highlight: .part(.spoilerText))
    public static let spoilerButton = AppearanceText(id: "spoilerButton", name: String(localized: "開くボタン", bundle: .module), size: -2, weight: .semibold, emojis: .none, highlight: .part(.spoilerButton))
    /// コンポーネント「注意書きの文字」。
    public static let spoilerText = AppearanceText(id: "spoilerText", name: String(localized: "注意書き", bundle: .module), emojis: .custom, highlight: .part(.placedSpoilerText))
    /// フィルターの警告。フィルターの名前が入る。
    public static let filterWarning = AppearanceText(id: "filterWarning", name: String(localized: "警告", bundle: .module), emojis: .unicode, highlight: .part(.filterWarning))
    public static let filterWarningButton = AppearanceText(id: "filterWarningButton", name: String(localized: "開くボタン", bundle: .module), size: -2, weight: .semibold, emojis: .none, highlight: .part(.filterWarningButton))
    public static let linkCardTitle = AppearanceText(id: "linkCardTitle", name: String(localized: "タイトル", bundle: .module), weight: .semibold, emojis: .unicode, highlight: .part(.cardTitle))
    public static let linkCardDetail = AppearanceText(id: "linkCardDetail", name: String(localized: "サイト名と説明", bundle: .module), size: -3, emojis: .unicode, highlight: .firstOf([.part(.cardDetail), .part(.card)]))
    public static let pollOption = AppearanceText(id: "pollOption", name: String(localized: "選択肢", bundle: .module), emojis: .custom, highlight: .part(.pollOptions))
    /// 投票の票数や締め切りと、その横のボタン。
    public static let pollFooter = AppearanceText(id: "pollFooter", name: String(localized: "票数と締め切り", bundle: .module), size: -2, emojis: .none, highlight: .part(.pollSummary))
    /// 絵文字のリアクションのボタンの、絵文字と数。
    /// 絵文字がボタンの中身なので、カスタム絵文字を表示するかのスイッチは持たない。
    public static let reaction = AppearanceText(id: "reaction", name: String(localized: "絵文字と数", bundle: .module), emojis: .custom, highlight: .part(.reactionChips), hasShowsCustomEmojisSwitch: false)
    /// アクションバーの、返信、ブースト、お気に入りの件数。
    public static let actionBarCounts = AppearanceText(id: "actionBarCounts", name: String(localized: "件数", bundle: .module), emojis: .none, highlight: .firstOf([.part(.actionBarCounts), .part(.actionBar)]))
    /// 自分の投稿が自分のフィルターに一致したことを示す、本文の下の注記。フィルターの名前が入る。
    public static let filterNote = AppearanceText(id: "filterNote", name: String(localized: "注記", bundle: .module), size: -2, emojis: .unicode, highlight: .part(.filterNote))

    // MARK: 引用とXの投稿のカード

    public static let quoteName = AppearanceText(id: "quoteName", name: String(localized: "名前", bundle: .module), weight: .semibold, emojis: .custom, highlight: .part(.xPostName))
    public static let quoteHandle = AppearanceText(id: "quoteHandle", name: String(localized: "ハンドル", bundle: .module), emojis: .unicode, highlight: .firstOf([.part(.xPostHandle), .part(.xPostName)]), isLatinOnly: true)
    public static let quoteBody = AppearanceText(id: "quoteBody", name: String(localized: "本文", bundle: .module), emojis: .custom, highlight: .part(.xPostBody))

    // MARK: 通知

    /// 誰が何をしたかの行。名前と、絵文字のリアクションの通知の文に出るリアクションの絵文字が入る。
    public static let notificationHeader = AppearanceText(id: "notificationHeader", name: String(localized: "誰が何をしたかの行", bundle: .module), size: 2, emojis: .custom, highlight: .part(.notificationHeader))
    /// フォローなどの、誰が何をしたかの行だけの通知で、行の下に添えるハンドル。
    public static let notificationAccount = AppearanceText(id: "notificationAccount", name: String(localized: "ハンドル", bundle: .module), emojis: .unicode, highlight: .part(.notificationAccount), isLatinOnly: true)
    /// お気に入りやブーストで再掲する投稿の本文と注意書き。
    public static let notificationQuotedBody = AppearanceText(id: "notificationQuotedBody", name: String(localized: "本文", bundle: .module), emojis: .custom, highlight: .part(.quotedBodyText))
    /// 引用のある投稿を再掲するときに、カードの代わりに一番下に置く1行。
    public static let notificationQuotedNote = AppearanceText(id: "notificationQuotedNote", name: String(localized: "引用のある投稿を示す行", bundle: .module), size: -2, emojis: .none, highlight: .part(.quotedNote))
    /// メンションなどの投稿として出す通知の、誰が何をしたかを示すコンテキスト。
    public static let notificationContext = AppearanceText(id: "notificationContext", name: String(localized: "コンテキスト", bundle: .module), emojis: .custom, highlight: .part(.contextLine))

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

    /// 項目を生成した元のテキスト。テキストの項目でなければnil。
    public static func text(of value: AppearanceValue) -> AppearanceText? { byValueID[value.id] }

    /// テキストの項目がプレビューでハイライトする場所。テキストの項目でなければnil。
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

/// テキストの絵文字設定の現在値。
public struct TextEmojiSettings: Sendable, Equatable {
    /// カスタム絵文字の高さの、標準サイズ（文字サイズそのままの絵文字グリフの高さ）に対する倍率。
    public var customScale: Double
    /// Unicode絵文字グリフの高さの、標準サイズに対する倍率。
    public var unicodeScale: Double
    /// カスタム絵文字を表示するか。falseの場合はショートコードのテキストも表示しない。
    public var showsCustom: Bool
    /// アニメーションするカスタム絵文字を動かすか。
    public var animatesCustom: Bool
}
