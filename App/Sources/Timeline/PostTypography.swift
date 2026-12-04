import SciaCore
import UIKit

/// 投稿と通知の文字の大きさと太さ。本文は、iPhoneの文字サイズが標準のときの本文の大きさに設定の差を足し、ほかの文字は本文との差で決める。
/// どの文字も本文と同じ`UIFontMetrics`で伸び縮みさせるので、iPhoneの文字サイズを変えても釣り合いを保ったまま一緒に大きくなる。
struct PostTypography: Equatable {
    enum Role: CaseIterable {
        case body
        case namePrimary
        case nameSecondary
        case time
        case actionBarCounts
        case context
        case contextSecondary
        case contextLabel
        case spoilerButton
        case linkCardTitle
        case linkCardDetail
        case pollFooter
        /// 絵文字のリアクションのボタンの、絵文字と数。
        case reaction
        case filterNote
        case xPostName
        case xPostHandle
        case xPostBody
        case contextSymbol
        case visibility
        case edited
        case attachmentSymbols
        /// 注意書きのボックスの文字。
        case spoiler
        /// 部品「注意書きの文字」。
        case spoilerText
        case filterWarning
        case filterWarningButton
        case pollOption
        /// 通知の、誰が何をしたかの行。
        case notificationHeader
        /// 通知の種類を示すアイコン。
        case notificationSymbol
        /// メンションなどの投稿として出す通知の、コンテキスト。
        case notificationContext
        /// フォローなどの通知で、誰が何をしたかの行の下に添えるハンドル。
        case notificationAccount
        /// お気に入りやブーストの通知で再掲する投稿の本文と注意書き。
        case notificationQuotedBody
        /// 再掲する投稿が引用のある投稿であることを示す1行。
        case notificationQuotedNote

        /// 役割の文字のテキスト（docs/appearance.mdの「テキスト」）。アイコンは文字ではないのでnil。
        var text: AppearanceText? {
            typealias T = AppearanceTexts
            return switch self {
            case .body: T.body
            case .namePrimary: T.name
            case .nameSecondary: T.handle
            case .time: T.time
            case .actionBarCounts: T.actionBarCounts
            case .context: T.contextName
            case .contextSecondary: T.contextSecondary
            case .contextLabel: T.contextLabel
            case .spoilerButton: T.spoilerButton
            case .linkCardTitle: T.linkCardTitle
            case .linkCardDetail: T.linkCardDetail
            case .pollFooter: T.pollFooter
            case .reaction: T.reaction
            case .filterNote: T.filterNote
            case .xPostName: T.quoteName
            case .xPostHandle: T.quoteHandle
            case .xPostBody: T.quoteBody
            case .edited: T.edited
            case .spoiler: T.spoiler
            case .spoilerText: T.spoilerText
            case .filterWarning: T.filterWarning
            case .filterWarningButton: T.filterWarningButton
            case .pollOption: T.pollOption
            case .notificationHeader: T.notificationHeader
            case .notificationContext: T.notificationContext
            case .notificationAccount: T.notificationAccount
            case .notificationQuotedBody: T.notificationQuotedBody
            case .notificationQuotedNote: T.notificationQuotedNote
            case .contextSymbol, .visibility, .attachmentSymbols, .notificationSymbol: nil
            }
        }

        /// 大きさの項目。
        var setting: AppearanceValue {
            switch self {
            case .contextSymbol: AppearanceCatalog.contextSymbolText
            case .visibility: AppearanceCatalog.visibilityText
            case .attachmentSymbols: AppearanceCatalog.attachmentSymbolsText
            case .notificationSymbol: NotificationAppearanceCatalog.symbolText
            default: text?.size ?? AppearanceTexts.body.size
            }
        }
    }

    /// 本文の文字の基準にする文字の種類。以前は本文をこの大きさで描いていた。
    private static let textStyle = UIFont.TextStyle.subheadline
    /// 差の付いていない、標準の文字サイズでの本文の書体。
    private static let standardDescriptor = UIFontDescriptor.preferredFontDescriptor(
        withTextStyle: textStyle,
        compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)
    )
    private static let weightedDescriptors = TextWeight.allCases.map { standardDescriptor.withWeight($0) }
    /// 標準の文字サイズでの大きさの下限。差を足して0以下になると、UIKitは0ptを書体の標準の大きさとして扱い、小さくしたつもりが大きくなるため。
    static let minimumPointSize: CGFloat = 1

    /// 役割ごとの差。本文は標準の大きさとの差、ほかは本文との差。
    private var offsets: [Role: CGFloat]
    /// 役割ごとの太さ。太さを持たない役割は入れない。
    private var weights: [Role: TextWeight]
    /// 役割ごとの、カスタム絵文字でない絵文字の倍率。絵文字の入りえない役割は入れない。
    private var unicodeEmojiScales: [Role: CGFloat]

    @MainActor
    init(settings: AppSettings) {
        self.init(AppearanceSource(settings: settings))
    }

    @MainActor
    private init(_ source: AppearanceSource) {
        self.init(post: PostRowAppearance(source), quote: QuoteRowAppearance(source), notification: NotificationRowAppearance(source))
    }

    /// 部品ごとの外観設定型から作る（docs/appearance.mdの「設定の画面の作り方」）。役割ごとに、その文字を持つ部品の外観設定から参照する。
    @MainActor
    init(post: PostRowAppearance, quote: QuoteRowAppearance, notification: NotificationRowAppearance) {
        var offsets: [Role: CGFloat] = [:]
        var weights: [Role: TextWeight] = [:]
        var unicodeEmojiScales: [Role: CGFloat] = [:]
        for role in Role.allCases {
            switch Self.source(of: role, post: post, quote: quote, notification: notification) {
            case .text(let text):
                offsets[role] = CGFloat(text.size)
                weights[role] = TextWeight(value: text.weight)
                if role.text?.emojiScale != nil {
                    unicodeEmojiScales[role] = CGFloat(text.emojis.unicodeScale)
                }
            case .symbol(let size):
                offsets[role] = CGFloat(size)
            }
        }
        // 本文のほかの役割の大きさは本文との差なので、本文の大きさは本文の部品から読む。
        offsets[.body] = CGFloat(post.body.text.size)
        self.offsets = offsets
        self.weights = weights
        self.unicodeEmojiScales = unicodeEmojiScales
    }

    private enum Source {
        case text(TextAppearance)
        /// アイコンの大きさ。本文との差。
        case symbol(Double)
    }

    @MainActor
    private static func source(of role: Role, post: PostRowAppearance, quote: QuoteRowAppearance, notification: NotificationRowAppearance) -> Source {
        switch role {
        case .body: .text(post.body.text)
        case .namePrimary: .text(post.name.text)
        case .nameSecondary: .text(post.handle.text)
        case .time: .text(post.time.text)
        case .actionBarCounts: .text(post.actionBar.counts)
        case .context: .text(post.contextText.name)
        case .contextSecondary: .text(post.contextText.secondary)
        case .contextLabel: .text(post.contextText.label)
        case .spoilerButton: .text(post.spoiler.button)
        case .linkCardTitle: .text(post.linkCard.title)
        case .linkCardDetail: .text(post.linkCard.detail)
        case .pollFooter: .text(post.poll.footer)
        case .reaction: .text(post.reactions.text)
        case .filterNote: .text(post.filterNote.text)
        case .xPostName: .text(quote.name.text)
        case .xPostHandle: .text(quote.handle.text)
        case .xPostBody: .text(quote.body.text)
        case .contextSymbol: .symbol(post.contextSymbol.symbolSize)
        case .visibility: .symbol(post.visibility.symbolSize)
        case .edited: .text(post.edited.text)
        case .attachmentSymbols: .symbol(post.attachmentSymbols.symbolSize)
        case .spoiler: .text(post.spoiler.spoiler)
        case .spoilerText: .text(post.spoilerText.text)
        case .filterWarning: .text(post.filterWarning.warning)
        case .filterWarningButton: .text(post.filterWarning.button)
        case .pollOption: .text(post.poll.option)
        case .notificationHeader: .text(notification.header.text)
        case .notificationSymbol: .symbol(notification.symbol.size)
        case .notificationContext: .text(notification.context.text)
        case .notificationAccount: .text(notification.handle.text)
        case .notificationQuotedBody: .text(notification.body.text)
        case .notificationQuotedNote: .text(notification.quoteNote.text)
        }
    }

    /// どの値も既定値の文字。
    @MainActor static let standard = PostTypography(AppearanceSource.defaults())

    /// 役割の、カスタム絵文字でない絵文字の倍率。絵文字の入りえない役割は1。
    /// `RichTextRenderer`で描かない文字（リンクカードなど）に使う。`RichTextRenderer`で描く文字は、テキストの絵文字設定をレンダラーが適用する。
    func unicodeEmojiScale(_ role: Role) -> CGFloat {
        unicodeEmojiScales[role] ?? 1
    }

    /// 役割の太さ。太さを持たない役割はRegular。
    func weight(_ role: Role) -> TextWeight {
        weights[role] ?? .regular
    }

    /// iPhoneの文字サイズが標準のときの大きさ。
    func standardPointSize(_ role: Role) -> CGFloat {
        let body = Self.standardDescriptor.pointSize + (offsets[.body] ?? 0)
        let size = role == .body ? body : body + (offsets[role] ?? 0)
        return max(size, Self.minimumPointSize)
    }

    /// 標準の文字サイズで`size`にするための、設定の差。本文は標準の大きさとの差、ほかは本文との差。
    func offset(for role: Role, standardPointSize size: CGFloat) -> CGFloat {
        role == .body ? size - Self.standardDescriptor.pointSize : size - standardPointSize(.body)
    }

    /// - Parameter traits: 文字サイズを参照するトレイト（`UITraitCollection`）。nilなら現在のトレイトに従う。
    /// 大きさは`UIFontMetrics.scaledValue`で伸び縮みさせる。`scaledFont`は大きさを整数に丸め、標準でない文字サイズでは、1pt違う設定が同じ大きさになるため。
    /// このフォントは文字サイズの変更に自動では追従しないので、配置側は文字サイズが変わったら作り直す。
    /// - Parameter weight: 役割の太さの代わりに使う太さ。引用の作者の行のハンドルのように、役割の太さを名前にだけ当てるときに渡す。
    func font(_ role: Role, weight: TextWeight? = nil, compatibleWith traits: UITraitCollection? = nil) -> UIFont {
        let descriptor = Self.weightedDescriptors[(weight ?? self.weight(role)).rawValue]
        let size = UIFontMetrics(forTextStyle: Self.textStyle).scaledValue(for: standardPointSize(role), compatibleWith: traits)
        return UIFont(descriptor: descriptor, size: size)
    }
}

extension TextWeight {
    var fontWeight: UIFont.Weight {
        switch self {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        }
    }

    /// `font`の太さに近い段。太さを持たない書体はRegular。
    init(font: UIFont) {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        let value = (traits?[.weight] as? NSNumber).map { CGFloat($0.doubleValue) } ?? UIFont.Weight.regular.rawValue
        self = Self.allCases.min { abs($0.fontWeight.rawValue - value) < abs($1.fontWeight.rawValue - value) } ?? .regular
    }
}

extension UIFontDescriptor {
    /// 太さを`weight`にしたフォント記述子。ほかの属性（斜体など）は残す。Regularなら太さを足さず、そのまま返す。今までの書体と同じ描き方を保つため。
    func withWeight(_ weight: TextWeight) -> UIFontDescriptor {
        var traits = object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any] ?? [:]
        let current = (traits[.weight] as? NSNumber).map { CGFloat($0.doubleValue) }
        guard weight != .regular || current != nil else { return self }
        traits[.weight] = weight.fontWeight.rawValue
        return addingAttributes([.traits: traits])
    }
}
