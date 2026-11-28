import SciaCore
import UIKit

/// 投稿と通知の文字の大きさ。本文は、iPhoneの文字サイズが標準のときの本文の大きさに設定の差を足し、ほかの文字は本文との差で決める。
/// どの文字も本文と同じ`UIFontMetrics`で伸び縮みさせるので、iPhoneの文字サイズを変えても釣り合いを保ったまま一緒に大きくなる。
struct PostTypography: Equatable {
    enum Role: CaseIterable {
        case body
        case namePrimary
        case nameSecondary
        case time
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
        /// 通知の種類を示す記号。
        case notificationSymbol
        /// メンションなどの投稿として出す通知の、前置き。
        case notificationContext
        /// フォローなどの通知で、誰が何をしたかの行の下に添えるハンドル。
        case notificationAccount
        /// お気に入りやブーストの通知で再掲する投稿の本文と注意書き。
        case notificationQuotedBody
        /// 再掲する投稿が引用のある投稿であることを示す1行。
        case notificationQuotedNote

        var setting: AppearanceValue {
            switch self {
            case .body: AppearanceCatalog.bodyText
            case .namePrimary: AppearanceCatalog.namePrimaryText
            case .nameSecondary: AppearanceCatalog.nameSecondaryText
            case .time: AppearanceCatalog.timeText
            case .context: AppearanceCatalog.contextText
            case .contextSecondary: AppearanceCatalog.contextSecondaryText
            case .contextLabel: AppearanceCatalog.contextLabelText
            case .spoilerButton: AppearanceCatalog.spoilerButtonText
            case .linkCardTitle: AppearanceCatalog.linkCardTitleText
            case .linkCardDetail: AppearanceCatalog.linkCardDetailText
            case .pollFooter: AppearanceCatalog.pollFooterText
            case .reaction: AppearanceCatalog.reactionText
            case .filterNote: AppearanceCatalog.filterNoteText
            case .xPostName: AppearanceCatalog.xPostNameText
            case .xPostBody: AppearanceCatalog.xPostBodyText
            case .contextSymbol: AppearanceCatalog.contextSymbolText
            case .visibility: AppearanceCatalog.visibilityText
            case .edited: AppearanceCatalog.editedText
            case .attachmentSymbols: AppearanceCatalog.attachmentSymbolsText
            case .spoiler: AppearanceCatalog.spoilerBoxText
            case .spoilerText: AppearanceCatalog.spoilerTextText
            case .filterWarning: AppearanceCatalog.filterWarningText
            case .filterWarningButton: AppearanceCatalog.filterWarningButtonText
            case .pollOption: AppearanceCatalog.pollOptionText
            case .notificationHeader: NotificationAppearanceCatalog.headerText
            case .notificationSymbol: NotificationAppearanceCatalog.symbolText
            case .notificationContext: NotificationAppearanceCatalog.contextText
            case .notificationAccount: NotificationAppearanceCatalog.accountText
            case .notificationQuotedBody: NotificationAppearanceCatalog.quotedBodyText
            case .notificationQuotedNote: NotificationAppearanceCatalog.quotedNoteText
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
    /// 標準の文字サイズでの大きさの下限。差を足して0以下になると、UIKitは0ptを書体の標準の大きさとして扱い、小さくしたつもりが大きくなるため。
    static let minimumPointSize: CGFloat = 1

    /// 役割ごとの差。本文は標準の大きさとの差、ほかは本文との差。
    private var offsets: [Role: CGFloat]
    /// 名前の行の先頭の部分を太字にする。
    private var boldsName: Bool

    @MainActor
    init(settings: AppSettings) {
        offsets = Dictionary(uniqueKeysWithValues: Role.allCases.map { ($0, CGFloat(settings.value(of: $0.setting))) })
        boldsName = settings.appearance.boldsName
    }

    private init(offsets: [Role: CGFloat], boldsName: Bool) {
        self.offsets = offsets
        self.boldsName = boldsName
    }

    /// どの差も既定値の文字。
    static let standard = PostTypography(offsets: Dictionary(uniqueKeysWithValues: Role.allCases.map { ($0, CGFloat($0.setting.defaultValue)) }), boldsName: true)

    private func isBold(_ role: Role) -> Bool {
        switch role {
        case .namePrimary: boldsName
        case .spoilerButton, .filterWarningButton: true
        default: false
        }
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

    /// - Parameter traits: 文字サイズを読む特性。nilなら今の特性に従う。
    /// 大きさは`UIFontMetrics.scaledValue`で伸び縮みさせる。`scaledFont`は大きさを整数に丸め、標準でない文字サイズでは、1pt違う設定が同じ大きさになるため。
    /// この書体は文字サイズの変更に自動では付いてこないので、置く側は文字サイズが変わったら作り直す。
    func font(_ role: Role, compatibleWith traits: UITraitCollection? = nil) -> UIFont {
        var descriptor = Self.standardDescriptor
        if isBold(role), let bold = descriptor.withSymbolicTraits(.traitBold) {
            descriptor = bold
        }
        let size = UIFontMetrics(forTextStyle: Self.textStyle).scaledValue(for: standardPointSize(role), compatibleWith: traits)
        return UIFont(descriptor: descriptor, size: size)
    }
}
