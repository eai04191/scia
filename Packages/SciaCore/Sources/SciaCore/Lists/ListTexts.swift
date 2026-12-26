import Foundation

/// リストを作る、名前と設定を変える、消すときと、「リストに追加」と「メンバーを追加」のシートに出す文言。
/// 「リストに追加」の失敗は`ListMembershipModel.Operation.failureTitle`、返信の表示の選択肢は`ListRepliesPolicy.title`、消す確認は`Confirmation.deletingList(title:)`にある。
public enum ListTexts {
    public static let create = String(localized: "リストを作成", bundle: .module, comment: "リストを作るアラートのタイトル。「リストに追加」のシートの、リストを作るボタンにも使う。")
    public static let createAction = String(localized: "作成", bundle: .module, comment: "リストを作るアラートの、作るボタン。")

    public static func createFailure(account: String?) -> String {
        if let account {
            return String(localized: "\(account)でリストを作成できませんでした", bundle: .module, comment: "リストを作れなかったときの文言。`account`は、ほかのアカウントのリストを作るときの、そのアカウントの`@username`。")
        }
        return String(localized: "リストを作成できませんでした", bundle: .module, comment: "リストを作れなかったときの文言。`account`は、ほかのアカウントのリストを作るときの、そのアカウントの`@username`。")
    }

    public static let name = String(localized: "リストの名前", bundle: .module, comment: "名前を変えるアラートのタイトルと、名前の入力欄のプレースホルダ。")
    public static let saveName = String(localized: "保存", bundle: .module, comment: "名前を変えるアラートの、保存するボタン。")
    public static let renameFailure = String(localized: "リストの名前を変更できませんでした", bundle: .module)
    public static let repliesPolicyFailure = String(localized: "返信の表示を変更できませんでした", bundle: .module)
    public static let exclusiveFailure = String(localized: "“ホームに表示しない”を切り替えられませんでした", bundle: .module)
    public static let deleteFailure = String(localized: "リストを削除できませんでした", bundle: .module)
    public static let cancel = String(localized: "キャンセル", bundle: .module, comment: "名前を入れるアラートの、やめるボタン。")

    /// リストのタイムラインの右上のメニュー。
    public enum Menu {
        public static let button = String(localized: "リスト", bundle: .module, comment: "メニューのボタンの名前。右上に入り切らず「さらに表示」にまとめられたときに出る。")
        public static let rename = String(localized: "名前を変える", bundle: .module)
        public static let members = String(localized: "メンバー", bundle: .module)
        public static let repliesPolicy = String(localized: "返信の表示", bundle: .module)
        public static let exclusive = String(localized: "ホームに表示しない", bundle: .module)
        public static let delete = String(localized: "削除", bundle: .module)
    }

    public static let addMember = String(localized: "メンバーを追加", bundle: .module, comment: "リストの画面の、メンバーを足すボタン。")

    /// 「メンバーを追加」のシート。
    public enum MemberSearch {
        public static let title = String(localized: "メンバーを追加", bundle: .module)
        public static let hint = String(localized: "フォローしている人を名前かハンドルで探します。", bundle: .module, comment: "何も打っていないときに出す案内。")
        public static let prompt = String(localized: "フォローしている人を探す", bundle: .module)
        public static let done = String(localized: "完了", bundle: .module)
        public static let retry = String(localized: "再試行", bundle: .module, comment: "探せなかったときに、理由の下に出すボタン。")
    }

    /// 「リストに追加」のシート。
    public enum Membership {
        public static let title = String(localized: "リストに追加", bundle: .module)
        public static let done = String(localized: "完了", bundle: .module)
        public static let cancel = String(localized: "キャンセル", bundle: .module)
        public static let loadFailed = String(localized: "読み込めませんでした", bundle: .module)
        public static let reload = String(localized: "再読み込み", bundle: .module)
        public static let blocked = String(localized: "ブロックしているかされているため、フォローもリストへの追加もできません。", bundle: .module, comment: "ブロックしているかされているときに、リストの下に出す文言。")
    }
}
