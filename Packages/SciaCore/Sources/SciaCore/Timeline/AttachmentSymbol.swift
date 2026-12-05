import Foundation

/// レイアウトのコンポーネント「添付のアイコン」に並べるアイコン。仕様はdocs/post-layout.mdの「部品」にある。
public enum AttachmentSymbol: Hashable, Sendable {
    case image
    /// 動画とGIF。
    case video
    case audio
    case poll
    case linkCard
    case quote

    public var symbolName: String {
        switch self {
        case .image: "photo"
        case .video: "play.rectangle"
        case .audio: "waveform"
        case .poll: "chart.bar.xaxis"
        case .linkCard: "link"
        case .quote: "quote.bubble"
        }
    }

    public var title: String {
        switch self {
        case .image: String(localized: "画像", bundle: .module, comment: "読み上げで、アイコンの代わりに読む名前。")
        case .video: String(localized: "動画", bundle: .module, comment: "読み上げで、アイコンの代わりに読む名前。")
        case .audio: String(localized: "音声", bundle: .module, comment: "読み上げで、アイコンの代わりに読む名前。")
        case .poll: String(localized: "投票", bundle: .module, comment: "読み上げで、アイコンの代わりに読む名前。")
        case .linkCard: String(localized: "リンクカード", bundle: .module, comment: "読み上げで、アイコンの代わりに読む名前。")
        case .quote: String(localized: "引用", bundle: .module, comment: "読み上げで、アイコンの代わりに読む名前。")
        }
    }

    /// `status`に含まれる添付を、メディア、投票、リンクカード、引用の順に種類ごとに1つずつ返す。メディアは画像、動画とGIF、音声の順。未知の種類の添付ファイルは含めない。
    public static func symbols(of status: Status) -> [AttachmentSymbol] {
        let kinds = status.mediaAttachments.map(\.type)
        var symbols: [AttachmentSymbol] = []
        if kinds.contains(.image) { symbols.append(.image) }
        if kinds.contains(.video) || kinds.contains(.gifv) { symbols.append(.video) }
        if kinds.contains(.audio) { symbols.append(.audio) }
        if status.poll != nil { symbols.append(.poll) }
        if LinkCard(status: status) != nil { symbols.append(.linkCard) }
        if status.quote != nil { symbols.append(.quote) }
        return symbols
    }

    /// VoiceOverで読み上げるテキスト。
    public static func spokenText(_ symbols: [AttachmentSymbol]) -> String {
        symbols.map(\.title).joinedAsTextList
    }
}
