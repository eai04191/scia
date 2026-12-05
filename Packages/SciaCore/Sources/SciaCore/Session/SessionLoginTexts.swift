import Foundation

/// ログインの画面の文言。
public enum LoginTexts {
    public static let serverHeader = String(localized: "サーバー", bundle: .module)
    public static let serverFooter = String(localized: "アカウントがあるMastodonのサーバーのアドレス", bundle: .module)
    public static let serverListCredit = String(localized: "サーバーのリストの提供: [FediDB](https://fedidb.com)", bundle: .module, comment: "サーバーのリストの提供元を示す文。Markdownのリンクを含む。")
    public static let privateLogin = String(localized: "プライベート", bundle: .module, comment: "Safariのログイン状態を使わずにログインする項目。")
    public static let privateLoginSubtitle = String(localized: "Safariのログイン状態を使わない", bundle: .module)
    public static let logIn = String(localized: "ログイン", bundle: .module)
    public static let loggingInValue = String(localized: "ログイン中", bundle: .module, comment: "サーバーの応答や認可を待つ間の、ログインボタンのVoiceOverの値。")
    public static let addAccountTitle = String(localized: "アカウントを追加", bundle: .module, comment: "アカウントを追加するときの画面のタイトル。")
    public static let cancel = String(localized: "キャンセル", bundle: .module)
}

/// アカウントの切り替え、追加、ログアウト、ログインし直しの文言。
public enum AccountSwitchTexts {
    public static let addAccount = String(localized: "アカウントを追加", bundle: .module, comment: "アカウントメニューの、アカウントを追加する項目。")
    public static let cancel = String(localized: "キャンセル", bundle: .module)

    /// ログアウトするかを確かめるアラート。
    public enum LoggingOut {
        public static func title(handle: String) -> String {
            String(localized: "\(handle)からログアウトしますか？", bundle: .module)
        }

        /// - Parameter discardsDraft: ログアウトするアカウントのサーバーの投稿の編集、削除して再投稿、予約の再投稿を書いている。ほかのアカウントでは続けられず、下書きを捨てるため、添える。
        public static func message(discardsDraft: Bool) -> String {
            discardsDraft
                ? String(localized: "アカウントの情報はこのデバイスから削除されます。もう一度使うにはログインし直す必要があります。書きかけの投稿も破棄されます。", bundle: .module)
                : String(localized: "アカウントの情報はこのデバイスから削除されます。もう一度使うにはログインし直す必要があります。", bundle: .module)
        }

        public static let confirm = String(localized: "ログアウト", bundle: .module)
    }

    public static func removedAccount(handle: String) -> String {
        String(localized: "\(handle)からはログアウトしました。", bundle: .module, comment: "この端末でログアウトしたアカウントで、開いたままのシートなどから送ろうとしたときの理由。端末から消したアカウントはログインし直しても戻さないので、「ログインし直す」は添えない。")
    }

    public static let reauthenticationFailure = String(localized: "ログインし直せませんでした", bundle: .module)
    public static let logOutFailure = String(localized: "ログアウトできませんでした", bundle: .module)

    public static func differentAccountLoggedIn(expected: String, actual: String) -> String {
        String(localized: "\(actual)でログインされました。\(expected)でログインし直してください。", bundle: .module, comment: "ログインし直しで、元とは別のアカウントでログインされた理由。")
    }

    public static let accountsUnavailable = String(localized: "アカウントの情報を読み書きできません。アプリを再起動してください。", bundle: .module, comment: "起動時にKeychainを読めず、アカウントを保存できない理由。")
}
