import Foundation

/// 自分のプロフィール編集画面と、アバターやヘッダー画像の切り抜き画面に出す文言。
/// 変更を保存せずに閉じるときの確認は`ProfileTexts.Discard`にある。
public enum ProfileEditTexts {
    public static let title = String(localized: "プロフィールを編集", bundle: .module)
    public static let save = String(localized: "保存", bundle: .module)
    public static let saveFailure = String(localized: "プロフィールを保存できませんでした", bundle: .module)
    public static let retry = String(localized: "再試行", bundle: .module, comment: "プロフィールを読めなかったときの、再試行のボタン。")
    public static let customEmoji = String(localized: "カスタム絵文字", bundle: .module, comment: "入力欄の下に出す、カスタム絵文字のパレットを開くボタンの読み上げ。")
    public static let delete = String(localized: "削除", bundle: .module, comment: "補足情報、注目のハッシュタグ、紹介しているユーザーの行を消すボタン。")

    /// セクションの見出し。
    public enum Section {
        public static let displayName = String(localized: "表示名", bundle: .module)
        public static let note = String(localized: "自己紹介", bundle: .module)
        public static let fields = String(localized: "補足情報", bundle: .module)
        public static let featuredTags = String(localized: "注目のハッシュタグ", bundle: .module)
        public static let endorsements = String(localized: "紹介しているユーザー", bundle: .module)
    }

    public static let displayName = String(localized: "表示名", bundle: .module, comment: "表示名の入力欄のプレースホルダと読み上げ。")
    public static let note = String(localized: "自己紹介", bundle: .module, comment: "自己紹介の入力欄のプレースホルダと読み上げ。")

    /// 補足情報の行。
    public enum Field {
        public static let add = String(localized: "補足情報を追加", bundle: .module)
        public static let namePlaceholder = String(localized: "ラベル", bundle: .module)
        public static let nameAccessibilityLabel = String(localized: "補足情報のラベル", bundle: .module)
        public static let valuePlaceholder = String(localized: "内容", bundle: .module)
        public static let valueAccessibilityLabel = String(localized: "補足情報の内容", bundle: .module)
        public static let nameMissing = String(localized: "内容を書いた行にはラベルも書いてください", bundle: .module, comment: "内容を入力してラベルを入力していない行があるときに、セクションの下に出す文言。")

        public static func tooLong(limit: Int) -> String {
            String(localized: "ラベルと内容は\(limit)文字までです", bundle: .module, comment: "ラベルか内容が長すぎる行があるときに、セクションの下に出す文言。")
        }
    }

    /// 注目のハッシュタグと紹介しているユーザーを足す入力欄。
    public enum AddField {
        public static let featuredTagPlaceholder = String(localized: "ハッシュタグを追加", bundle: .module)
        public static let featuredTagAccessibilityLabel = String(localized: "注目のハッシュタグを追加", bundle: .module)
        public static let endorsementPlaceholder = String(localized: "ユーザーを追加", bundle: .module)
        public static let endorsementAccessibilityLabel = String(localized: "紹介するユーザーを追加", bundle: .module)
    }

    /// 注目のハッシュタグと紹介しているユーザーのセクションを、読み込み中と読み込み失敗時に表示する行。
    public enum SectionLoad {
        public static let loading = String(localized: "読み込み中", bundle: .module)
        public static let reload = String(localized: "再読み込み", bundle: .module, comment: "読めなかった行の名前。選択すると再読み込みする。")

        public static func failure(reason: String) -> String {
            String(localized: "読み込めませんでした。\(reason)", bundle: .module, comment: "読めなかった行の、名前の下に出す説明。`reason`は失敗の理由の文。")
        }
    }

    /// フォローの承認とbotのスイッチの行。
    public enum Flag {
        public static let locked = String(localized: "フォローを承認制にする", bundle: .module)
        public static let lockedDetail = String(localized: "フォローリクエストを承認した人だけがフォローできます", bundle: .module)
        public static let bot = String(localized: "botのアカウントとして示す", bundle: .module)
        public static let botDetail = String(localized: "自動で投稿するアカウントだとほかの人に伝わります", bundle: .module)
    }

    /// アバターとヘッダー画像のメニュー。
    public enum ImageMenu {
        public static let pick = String(localized: "写真を選ぶ", bundle: .module)
        public static let revert = String(localized: "変更を取り消す", bundle: .module)
        public static let remove = String(localized: "削除", bundle: .module)
    }

    public static let imageLoadFailure = String(localized: "画像を読み込めませんでした", bundle: .module, comment: "選んだ写真を読めなかったときの文言。")
    public static let imageUnreadable = String(localized: "選んだ画像を読み込めませんでした。別の画像を選んでください。", bundle: .module, comment: "選んだ写真を読めなかったときの理由。")

    /// 切り抜き画面。
    public enum Crop {
        public static let done = String(localized: "完了", bundle: .module)
        public static let aspect = String(localized: "縦横比", bundle: .module, comment: "ヘッダー画像の縦横比を選ぶ部品の読み上げ。")
    }
}

extension ProfileImage {
    public var title: String {
        switch self {
        case .avatar: String(localized: "アバター", bundle: .module, comment: "アバターかヘッダー画像の名前。編集画面とプロフィール画面の読み上げに使う。")
        case .header: String(localized: "ヘッダー画像", bundle: .module, comment: "アバターかヘッダー画像の名前。編集画面とプロフィール画面の読み上げに使う。")
        }
    }

    public var cropTitle: String {
        switch self {
        case .avatar: String(localized: "アバターを切り抜く", bundle: .module, comment: "切り抜き画面のタイトル。")
        case .header: String(localized: "ヘッダー画像を切り抜く", bundle: .module, comment: "切り抜き画面のタイトル。")
        }
    }
}

extension ProfileImageChange {
    public func accessibilityValue(isSet: Bool) -> String {
        switch self {
        case .keep: isSet ? String(localized: "設定済み", bundle: .module, comment: "編集画面の、アバターとヘッダー画像のボタンの読み上げの値。`isSet`は、現在のプロフィールに画像があるか。") : String(localized: "未設定", bundle: .module, comment: "編集画面の、アバターとヘッダー画像のボタンの読み上げの値。`isSet`は、現在のプロフィールに画像があるか。")
        case .replace: String(localized: "変更あり", bundle: .module, comment: "編集画面の、アバターとヘッダー画像のボタンの読み上げの値。`isSet`は、現在のプロフィールに画像があるか。")
        case .remove: String(localized: "削除予定", bundle: .module, comment: "編集画面の、アバターとヘッダー画像のボタンの読み上げの値。`isSet`は、現在のプロフィールに画像があるか。")
        }
    }
}
