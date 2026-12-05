import Foundation

/// 「操作の状況」画面の文言。
public enum OperationStatusTexts {
    public static let title = String(localized: "操作の状況", bundle: .module, comment: "画面のタイトル。アカウントメニューの、この画面を開く項目の名前にも使う。")
    public static let done = String(localized: "完了", bundle: .module)
    public static let empty = String(localized: "操作なし", bundle: .module)
    public static let emptyDescription = String(localized: "ダウンロードなどの進行中の操作と、失敗した操作がここに表示されます。", bundle: .module)
    public static let activitiesHeader = String(localized: "進行中", bundle: .module)
    public static let noFailures = String(localized: "失敗はありません", bundle: .module)
    public static let failuresHeader = String(localized: "最近の失敗", bundle: .module)

    /// - Parameter limit: 残す失敗の数（`OperationStatus.failureLimit`）。
    public static func failuresFooter(limit: Int) -> String {
        // iOSでは、SwiftUIの`Text`に数を埋めて出していて、`Text`が桁区切りを付けていたため、同じにする。
        String(localized: "直近の\(limit.formatted())件が表示されます。", bundle: .module, comment: "最近の失敗のセクションの注記。")
    }

    public static let delete = String(localized: "削除", bundle: .module, comment: "失敗の行をスワイプして削除するボタン。")
    public static let clearFailures = String(localized: "消去", bundle: .module, comment: "最近の失敗の見出しに添える、すべて消去するボタン。")

    public static let stop = String(localized: "中止", bundle: .module, comment: "進行中の操作を中止するボタンの読み上げ。")
    public static let openStatusHint = String(localized: "投稿を開きます。", bundle: .module, comment: "投稿に紐付く失敗の行のヒント。")
}

/// チップの列と、失敗理由を表示するコンポーネントの文言。
public enum NoticeTexts {
    public static func additionalCount(_ count: Int) -> String {
        String(localized: "+\(count)件", bundle: .module, comment: "チップに添える、ほかに表示されている件数。")
    }

    public static func accessibilityLabel(title: String, additionalCount: Int) -> String {
        String(localized: "\(title)、ほかに\(additionalCount)件", bundle: .module, comment: "ほかの件数を添えたチップの読み上げ。")
    }

    public static let close = String(localized: "閉じる", bundle: .module, comment: "チップを閉じるVoiceOverアクション。")
    public static let sizingSample = String(localized: "あ\nあ", bundle: .module, comment: "チップの列の高さを計測するための2行のサンプル文字列。表示しない。")

    public static let logIn = String(localized: "ログインし直す", bundle: .module, comment: "ログアウトされたアカウントにログインし直すボタン。")
    public static let logInPrompt = String(localized: "ログインし直してください", bundle: .module, comment: "チップの列の、ログインし直しを促すボタン。")
    public static let logInHint = String(localized: "ログインし直します。", bundle: .module)
    public static let reloadHint = String(localized: "再読み込みします。", bundle: .module)
}

/// ステータスバーの通知の文言。
public enum StatusBarTickerTexts {
    public static let openHint = String(localized: "通知タブを開きます。", bundle: .module, comment: "選択すると通知タブを開くことを示すヒント。")
}

extension StatusBarTickerItem {
    /// ステータスバーの通知の読み上げ。通知のタイムラインの行と同じく、誰が何をしたかを読み、続けて対象の投稿の文頭を読む。
    /// 絵文字のリアクションは、何の絵文字かまで読む。カスタム絵文字はショートコードで読む。
    public var accessibilityLabel: String {
        accessibilityLabel(name: account.displayNameOrUsername)
    }

    public func accessibilityLabel(name: String) -> String {
        let action: String
        if let emoji = reactionEmoji {
            action = String(localized: "\(name)が\(emoji.isCustom ? ":\(emoji.name):" : emoji.name)でリアクションしました", bundle: .module)
        } else {
            action = NotificationAppearance(kind).phrase.text(name: name)
        }
        return switch subject {
        case .text(let text): String(localized: "\(action)。\(text.plainText)", bundle: .module)
        case .media(_, _, let isImageOnly): isImageOnly ? String(localized: "\(action)。画像だけの投稿", bundle: .module) : String(localized: "\(action)。メディアだけの投稿", bundle: .module)
        case .handle(let handle): String(localized: "\(action)。\(handle)", bundle: .module)
        case .none: action
        }
    }
}
