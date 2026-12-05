import Foundation

/// プロフィールの画面と、そこから開くメモやプロフィールの編集で共通に使う文言。
/// 画面ごとの文言は`AccountNoteTexts`、`ProfileEditTexts`、`ReportTexts`にある。
public enum ProfileTexts {
    public static let loadFailure = String(localized: "プロフィールを読み込めませんでした", bundle: .module, comment: "プロフィールを読めなかったときの文言。プロフィールの画面と、自分のプロフィールの編集の画面で使う。")

    public static func characterCount(_ count: Int) -> String {
        String(localized: "\(count)文字", bundle: .module, comment: "書いた文字数。メモの欄と通報の補足で揃え、3桁の区切りを付けない。")
    }

    public static let retry = String(localized: "再試行", bundle: .module, comment: "プロフィールを読めなかったときの、再試行のボタン。")
    public static let userMenu = String(localized: "ユーザーのメニュー", bundle: .module, comment: "右上の、ユーザーのメニューを出すボタンの読み上げ。")

    /// ヘッダーに出す文言。
    public enum Header {
        public static let countSeparator = String(localized: "　", bundle: .module, comment: "投稿、フォロー、フォロワーの数のあいだに置く空白（全角の空白1つ）。")
        public static let relationshipFailure = String(localized: "読み込みエラー", bundle: .module, comment: "フォローの関係を読めなかったときに、フォローのボタンの場所に出す文言。")
        public static let relationshipRetry = String(localized: "再試行", bundle: .module)
        public static let relationshipRetryHint = String(localized: "フォローの状態を再読み込みします。", bundle: .module)
        public static let relationshipLoading = String(localized: "フォローの状態を読み込み中", bundle: .module, comment: "関係を読む前の、フォローのボタンの読み上げ。")
        public static let followedBy = String(localized: "フォローされています", bundle: .module, comment: "相手にフォローされていることを示すバッジ。")
        public static let showMore = String(localized: "さらに表示", bundle: .module, comment: "長い自己紹介を折りたたんでいるときの、開くボタン。")
        public static let remoteAccount = String(localized: "ほかのサーバーのアカウント", bundle: .module, comment: "ほかのサーバーのアカウントであることを示す1行と、その横のボタン。")
        public static let openOriginal = String(localized: "元のサーバーで開く", bundle: .module)
        public static let moved = String(localized: "新しいアカウントに引っ越しました", bundle: .module, comment: "引っ越したアカウントの、引っ越し先のカードの上に出す文。")
        /// 引っ越し先のカードの読み上げ。カードを1つのボタンとして読ませる。
        public static func movedAccessibilityLabel(name: String, acct: String) -> String {
            TextLists.joined([moved, TextLists.account(name: name, acct: acct)])
        }
        public static let verified = String(localized: "確認済み", bundle: .module, comment: "補足情報の値のリンク先に、このアカウントへのリンクがあると確かめられたときの読み上げの値。")
        public static let followingListAccessibilityName = String(localized: "フォローしている人のリスト", bundle: .module)
        public static let followersListAccessibilityName = String(localized: "フォロワーのリスト", bundle: .module)

        /// 投稿の数。数を目立たせる。
        public static func statusesCount(_ count: Int) -> PostTexts.EmphasizedText {
            countText(count, label: String(localized: "投稿", bundle: .module))
        }

        /// フォローしている人の数。数を目立たせる。
        public static func followingCount(_ count: Int) -> PostTexts.EmphasizedText {
            countText(count, label: String(localized: "フォロー", bundle: .module))
        }

        /// フォロワーの数。数を目立たせる。
        public static func followersCount(_ count: Int) -> PostTexts.EmphasizedText {
            countText(count, label: String(localized: "フォロワー", bundle: .module))
        }

        private static func countText(_ count: Int, label: String) -> PostTexts.EmphasizedText {
            let number = count.formatted()
            let text = "\(number) \(label)"
            return PostTexts.EmphasizedText(text: text, emphasis: text.startIndex..<text.index(text.startIndex, offsetBy: number.count))
        }
    }

    /// 「投稿」のタブの絞り込み。
    public enum PostsFilter {
        public static let accessibilityLabel = String(localized: "投稿の絞り込み", bundle: .module, comment: "絞り込みのボタンの読み上げ。")
        public static let showReplies = String(localized: "返信を表示", bundle: .module)
        public static let showBoosts = String(localized: "ブーストを表示", bundle: .module)
        public static let menuTitle = String(localized: "自分のスレッドの続きは返信を隠しても表示します", bundle: .module, comment: "絞り込みのメニューの見出し。")

        public static func accessibilityValue(_ filter: ProfilePostsFilter) -> String {
            let shown = [filter.showsReplies ? showReplies : nil, filter.showsBoosts ? showBoosts : nil].compactMap { $0 }
            return shown.isEmpty ? String(localized: "返信とブーストを表示しない", bundle: .module, comment: "絞り込みのボタンの読み上げの値。表示しているものを並べる。") : shown.joinedAsTextList
        }
    }

    /// 注目のハッシュタグと紹介しているユーザーの棚。
    public enum Shelf {
        public static let featuredTags = String(localized: "注目のハッシュタグ", bundle: .module)
        public static let endorsements = String(localized: "紹介しているユーザー", bundle: .module)
        public static let showAll = String(localized: "すべて見る", bundle: .module, comment: "紹介しているユーザーの棚の終わりに置く、すべてを開くカード。")

        public static func featuredTagAccessibilityLabel(name: String, statusesCount: Int) -> String {
            String(localized: "#\(name)、\(statusesCount)件の投稿", bundle: .module, comment: "注目のハッシュタグのチップの読み上げ。")
        }

        /// 固定された投稿のカードの読み上げ。本文、添付ファイルの数、日時を、あるものだけ並べる。
        public static func pinnedAccessibilityLabel(body: String?, attachmentCount: Int, date: String?) -> String {
            let attachments = attachmentCount == 0 ? nil : String(localized: "添付ファイル\(attachmentCount)件", bundle: .module)
            return [body, attachments, date].compactMap(\.self).joinedAsTextList
        }
    }

    /// 変更を保存せずに閉じようとしたときの確認シート。
    public enum Discard {
        public static let message = String(localized: "変更を保存していません", bundle: .module)
        public static let discard = String(localized: "変更を破棄", bundle: .module)
        public static let keepEditing = String(localized: "編集を続ける", bundle: .module)
    }
}

/// 自分にしか見えないメモの入力画面とプロフィールの欄に出す文言。
public enum AccountNoteTexts {
    public static let title = String(localized: "メモ", bundle: .module, comment: "入力画面のタイトルと入力欄の読み上げ、プロフィールの欄の見出し。")
    public static let save = String(localized: "保存", bundle: .module)
    public static let placeholder = String(localized: "メモを追加", bundle: .module)
    public static let saveFailure = String(localized: "メモを保存できませんでした", bundle: .module)
    public static let edit = String(localized: "メモを編集", bundle: .module, comment: "プロフィールの文章のメニューの先頭に足す項目と、メモがあるときのユーザーのメニューの項目。")
    public static let editHint = String(localized: "メモを編集します。", bundle: .module, comment: "プロフィールの欄を選択したときの、読み上げのヒント。")

    public static func header(acct: String) -> String {
        String(localized: "@\(acct)についての自分にしか見えないメモ", bundle: .module, comment: "入力画面の入力欄の見出し。")
    }

    public static func accessibilityLabel(note: String) -> String {
        String(localized: "メモ、\(note)", bundle: .module, comment: "プロフィールの欄の読み上げ。")
    }
}

extension ProfileTab {
    public var title: String {
        switch self {
        case .posts: String(localized: "投稿", bundle: .module, comment: "プロフィールのタブの切り替えに出す名前。")
        case .media: String(localized: "メディア", bundle: .module, comment: "プロフィールのタブの切り替えに出す名前。")
        }
    }
}

extension FollowState {
    /// フォローのボタンに出しうる文字。ボタンの幅を、このうちいちばん長いものに合わせる。
    public static let allButtonTitles: [String] = [
        FollowState.notFollowing(locked: false), .notFollowing(locked: true), .requested, .following, .myself,
    ].compactMap(\.buttonTitle)
}
