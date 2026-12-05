import Foundation

/// 予約投稿の画面に出す文言。
public enum ScheduledStatusTexts {
    public static let title = String(localized: "予約投稿", bundle: .module)
    public static let reschedule = String(localized: "日時を変える", bundle: .module, comment: "行の操作の名前。メニュー、スワイプ、VoiceOverの操作で同じ名前にする。")
    public static let rewrite = String(localized: "投稿欄に戻して再投稿", bundle: .module)
    public static let cancel = String(localized: "取り消す", bundle: .module)
    public static let rescheduleHint = String(localized: "日時を変えます。", bundle: .module, comment: "行を選択すると日時を変えることの、読み上げのヒント。")

    public static let loadFailure = String(localized: "読み込めませんでした", bundle: .module)
    public static let reload = String(localized: "再読み込み", bundle: .module)
    public static let empty = String(localized: "予約した投稿はありません", bundle: .module)

    public static let rescheduleSheetTitle = String(localized: "予約の日時を変える", bundle: .module, comment: "日時を変更するシートのタイトルと、確定ボタン。")
    public static let rescheduleConfirm = String(localized: "変更", bundle: .module)
    public static let tooSoon = String(localized: "予約の日時は今から5分より後にしてください。", bundle: .module, comment: "選んでから決めるまでの間に、予約の日時が今から5分を切ったときの理由。")

    /// 投稿のコンテキストに書く、予約の中身の種類。
    public enum ContextPart: Sendable {
        case reply
        case quote
        case poll

        public var title: String {
            switch self {
            case .reply: String(localized: "返信", bundle: .module)
            case .quote: String(localized: "引用", bundle: .module)
            case .poll: String(localized: "投票", bundle: .module)
            }
        }
    }

    /// 投稿のコンテキストの文。返信、引用、投票の予約なら、そのことを並べて書く。
    public static func context(_ parts: [ContextPart]) -> String {
        parts.map(\.title).joinedAsAttributes
    }
}

extension ScheduledStatusesModel.Operation {
    public var failureTitle: String {
        switch self {
        case .reschedule: String(localized: "日時を変更できませんでした", bundle: .module, comment: "失敗の見出し。")
        case .cancel: String(localized: "予約を取り消せませんでした", bundle: .module, comment: "失敗の見出し。")
        }
    }
}
