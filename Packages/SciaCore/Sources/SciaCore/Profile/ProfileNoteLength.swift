import Foundation

/// プロフィールの自己紹介をどこまで表示してから「さらに表示」で展開するか。
public enum ProfileNoteLength: String, CaseIterable, Sendable {
    /// `collapsedLineCount`行で折りたたむ。
    case collapsed
    /// 最初から全文を表示する。
    case full

    /// 折りたたむときの行数。
    public static let collapsedLineCount = 3

    /// 折りたたむ行数。全文を表示するならnil。
    public var lineLimit: Int? {
        switch self {
        case .collapsed: Self.collapsedLineCount
        case .full: nil
        }
    }

    public var title: String {
        switch self {
        case .collapsed: String(localized: "\(Self.collapsedLineCount)行", bundle: .module, comment: "設定の選択肢の名前。")
        case .full: String(localized: "すべて", bundle: .module, comment: "設定の選択肢の名前。")
        }
    }
}
