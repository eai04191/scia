import Foundation

/// 付け外しの操作の、失敗の見出しと、済んだことのチップの文言。
/// 済んだことをいつ知らせるかは、docs/object-actions.mdの「結果のチップ」にある。
extension StatusInteractions.Action {
    /// - Parameter addsOnly: 今の状態によらず付ける操作（メニューで公開範囲を選んだブースト）。外すことがないので、付けられなかったことを言う。
    public func failureTitle(addsOnly: Bool = false) -> String {
        switch self {
        case .favourite: String(localized: "お気に入りを変更できませんでした", bundle: .module, comment: "失敗の見出し。")
        case .reblog: addsOnly ? String(localized: "ブーストできませんでした", bundle: .module, comment: "失敗の見出し。") : String(localized: "ブーストを変更できませんでした", bundle: .module, comment: "失敗の見出し。")
        case .bookmark: String(localized: "ブックマークを変更できませんでした", bundle: .module, comment: "失敗の見出し。")
        case .muteConversation: String(localized: "会話のミュートを変更できませんでした", bundle: .module, comment: "失敗の見出し。")
        case .pin: String(localized: "プロフィールの固定を変更できませんでした", bundle: .module, comment: "失敗の見出し。")
        case .emojiReaction: addsOnly ? String(localized: "リアクションできませんでした", bundle: .module, comment: "失敗の見出し。") : String(localized: "リアクションを変更できませんでした", bundle: .module, comment: "失敗の見出し。")
        }
    }

    /// - Parameter wasOn: 操作の前に付いていた。付いていたものは外したことを言う。
    public func doneTitle(wasOn: Bool) -> String {
        switch self {
        case .favourite: wasOn ? String(localized: "お気に入りを取り消しました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。") : String(localized: "お気に入りしました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。")
        case .reblog: wasOn ? String(localized: "ブーストを取り消しました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。") : String(localized: "ブーストしました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。")
        case .bookmark: wasOn ? String(localized: "ブックマークを外しました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。") : String(localized: "ブックマークしました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。")
        case .muteConversation: wasOn ? String(localized: "会話のミュートを解除しました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。") : String(localized: "会話をミュートしました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。")
        case .pin: wasOn ? String(localized: "プロフィールの固定を外しました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。") : String(localized: "プロフィールに固定しました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。")
        case .emojiReaction: wasOn ? String(localized: "リアクションを取り消しました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。") : String(localized: "リアクションしました", bundle: .module, comment: "済んだことのチップの文言。どちらにしたかを出す。")
        }
    }
}

/// 今のアカウントではないアカウントで行った操作の文言。今のアカウントのタイムラインの投稿は変わらないので、どのアカウントで行ったかを先頭に付ける。
public enum OtherAccountTexts {
    /// - Parameter handle: 行ったアカウントのハンドル（`Credential.handle`）。今のアカウントで行ったときはnilで、`title`のまま返す。
    public static func title(_ title: String, handle: String?) -> String {
        guard let handle else { return title }
        return String(localized: "\(handle)で\(title)", bundle: .module, comment: "済んだことか失敗の文`title`を、`handle`のアカウントで行ったことが分かる文にして返す。")
    }

    public static let deleted = String(localized: "投稿を削除しました", bundle: .module)
    public static let deleteFailure = String(localized: "投稿を削除できませんでした", bundle: .module)
    public static let edited = String(localized: "編集しました", bundle: .module)
    public static let scheduled = String(localized: "予約しました", bundle: .module)
    public static let posted = String(localized: "投稿しました", bundle: .module)
}
