import Foundation

/// 言語を選ぶシートと、投稿欄の言語のボタン。
public enum PostingLanguageTexts {
    public static let cancel = String(localized: "キャンセル", bundle: .module)
    public static let retry = String(localized: "再試行", bundle: .module)
    public static let searchPrompt = String(localized: "言語の名前", bundle: .module)
    public static let loadFailed = String(localized: "言語のリストを読み込めませんでした", bundle: .module)
    public static let serverDecides = String(localized: "サーバーに任せる", bundle: .module, comment: "言語を決めず、サーバーに任せるときの名前。")
}

/// 言語を選ぶシートで選ぶ対象。アカウントの既定を選ぶときは、タイトルと、言語を決めない行の文言を変える。
public enum PostingLanguagePurpose: Sendable {
    /// 書いている投稿の言語。
    case post
    /// アカウントの既定の言語（docs/account-screen.mdの「投稿のデフォルト」）。
    case accountDefault

    public var title: String {
        switch self {
        case .post: String(localized: "投稿の言語", bundle: .module, comment: "シートのタイトル。")
        case .accountDefault: String(localized: "言語", bundle: .module, comment: "シートのタイトル。")
        }
    }

    public func sectionTitle(of kind: PostingLanguageSection.Kind) -> String {
        switch (kind, self) {
        case (.defaultLanguage, .post): String(localized: "アカウントのデフォルト", bundle: .module, comment: "グループの見出し。")
        case (.defaultLanguage, .accountDefault): String(localized: "指定なし", bundle: .module, comment: "グループの見出し。")
        case (.recent, .post): String(localized: "最近選んだ言語", bundle: .module, comment: "グループの見出し。")
        case (.recent, .accountDefault): String(localized: "候補", bundle: .module, comment: "グループの見出し。")
        case (.all, _): String(localized: "すべての言語", bundle: .module, comment: "グループの見出し。")
        }
    }

    public var serverDecidesNote: String {
        switch self {
        case .post: String(localized: "デフォルトの言語が設定されていないため、サーバーが決めます", bundle: .module, comment: "言語を決めない行の、名前の下に出す説明。")
        case .accountDefault: String(localized: "言語を指定せず、投稿するときにサーバーが決めます", bundle: .module, comment: "言語を決めない行の、名前の下に出す説明。")
        }
    }
}
