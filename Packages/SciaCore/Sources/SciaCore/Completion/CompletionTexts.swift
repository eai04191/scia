import Foundation

/// 入力欄の補完候補リスト。
public enum CompletionTexts {
    public static let listLabel = String(localized: "補完の候補", bundle: .module)
    public static let failed = String(localized: "候補を読み込めませんでした", bundle: .module)
    public static let loading = String(localized: "候補を探しています", bundle: .module)

    public static func failedAccessibilityLabel(message: String) -> String {
        String(localized: "\(failed)。\(message)", bundle: .module, comment: "読み込めなかった行の読み上げ。")
    }

    /// ローカルの候補として表示したユーザーのサブタイトル。ハンドルに続けて、候補の由来を添える。
    /// ハンドルは長ければ省略し、添えた理由は省略せずに表示するため、ハンドルの範囲を添える。
    public static func localAccountSubtitle(acct: String, source: LocalMentionSource) -> PostTexts.EmphasizedText {
        let handle = "@\(acct)"
        let text = TextLists.attributes([handle, source.title])
        let start = text.range(of: handle)?.lowerBound ?? text.startIndex
        return PostTexts.EmphasizedText(text: text, emphasis: start..<text.index(start, offsetBy: handle.count))
    }

    public static func recentUses(_ count: Int) -> String {
        String(localized: "最近の投稿\(count.formatted())件", bundle: .module, comment: "ハッシュタグ候補の最近の投稿数。")
    }

    public static func hashtagAccessibilityLabel(name: String, note: String? = nil) -> String {
        note.map { String(localized: "ハッシュタグ \(name)、\($0)", bundle: .module, comment: "ハッシュタグ候補の読み上げ。自分のタグなら、表示した理由を続ける。") } ?? String(localized: "ハッシュタグ \(name)", bundle: .module, comment: "ハッシュタグ候補の読み上げ。自分のタグなら、表示した理由を続ける。")
    }

    public static func emojiAccessibilityLabel(name: String) -> String {
        String(localized: "絵文字 \(name)", bundle: .module, comment: "絵文字候補の読み上げ。カスタム絵文字はショートコード、Unicodeの絵文字は名前を渡す。")
    }

    public static func emojiAccessibilityLabel(alias: String, shortcode: String) -> String {
        String(localized: "絵文字 \(alias)、\(shortcode)", bundle: .module, comment: "エイリアスで一致したカスタム絵文字候補の読み上げ。一致したエイリアスとショートコードの両方を読む。")
    }
}

extension LocalMentionSource {
    public var title: String {
        switch self {
        case .reply: String(localized: "返信先", bundle: .module, comment: "検索結果より上に表示される理由が分かるよう、候補に添える由来の表示。")
        case .recent: String(localized: "前にメンションした人", bundle: .module, comment: "検索結果より上に表示される理由が分かるよう、候補に添える由来の表示。")
        }
    }
}

extension OwnHashtag.Source {
    public var title: String {
        switch self {
        case .featured(let count): String(localized: "プロフィールのタグ・投稿\(count.formatted())件", bundle: .module, comment: "検索結果より上に表示される理由が分かるよう、候補に添える自分のタグの説明。")
        case .recent: String(localized: "最近使ったタグ", bundle: .module, comment: "検索結果より上に表示される理由が分かるよう、候補に添える自分のタグの説明。")
        }
    }
}

extension CompletionKind {
    public var emptyTitle: String {
        switch self {
        case .mention: String(localized: "一致するアカウントがありません", bundle: .module, comment: "一致する候補がないときに出す文言。")
        case .hashtag: String(localized: "一致するハッシュタグがありません", bundle: .module, comment: "一致する候補がないときに出す文言。")
        case .emoji: String(localized: "一致する絵文字がありません", bundle: .module, comment: "一致する候補がないときに出す文言。")
        }
    }
}
