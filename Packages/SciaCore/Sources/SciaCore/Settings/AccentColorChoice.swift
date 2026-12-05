import Foundation

/// ボタンやリンクなど、選択できるものに付けるアプリのアクセントカラー。システムの色から選び、ライトとダーク、コントラストを上げる設定に合わせた色はシステムに任せる。
public enum AccentColorChoice: String, CaseIterable, Sendable {
    case blue
    case indigo
    case purple
    case pink
    case red
    case orange
    case yellow
    case green
    case mint
    case teal
    case cyan
    case brown
    case gray
    /// ライトでは黒、ダークでは白。本文の文字と同じ色になる。
    case monochrome

    /// 本文のリンクに下線を引く。本文の文字（モノトーン）や控えめな文字（グレー）と色で見分けられないため。
    public var underlinesLinks: Bool {
        switch self {
        case .gray, .monochrome: true
        default: false
        }
    }

    /// タブのアイコンを、アクセントカラーではなく本文の色の濃淡で描くか。タブバーは選んでいないタブを本文の色で描くので、
    /// モノトーンでは選んでいるタブと同じ色に、グレーでは選んでいるタブより濃くなる。そこでこの2つは、選んでいるタブを本文の色、選んでいないタブを一段薄い色で描く。
    public var drawsTabsInTextColors: Bool {
        self == .gray || self == .monochrome
    }

    /// ティントカラーが本文の色と同じで、色だけではオンとオフを見分けられないか。
    public var tintMatchesTextColor: Bool {
        self == .monochrome
    }

    public var title: String {
        switch self {
        case .blue: String(localized: "ブルー", bundle: .module, comment: "選択画面に出す名前。")
        case .indigo: String(localized: "インディゴ", bundle: .module, comment: "選択画面に出す名前。")
        case .purple: String(localized: "パープル", bundle: .module, comment: "選択画面に出す名前。")
        case .pink: String(localized: "ピンク", bundle: .module, comment: "選択画面に出す名前。")
        case .red: String(localized: "レッド", bundle: .module, comment: "選択画面に出す名前。")
        case .orange: String(localized: "オレンジ", bundle: .module, comment: "選択画面に出す名前。")
        case .yellow: String(localized: "イエロー", bundle: .module, comment: "選択画面に出す名前。")
        case .green: String(localized: "グリーン", bundle: .module, comment: "選択画面に出す名前。")
        case .mint: String(localized: "ミント", bundle: .module, comment: "選択画面に出す名前。")
        case .teal: String(localized: "ティール", bundle: .module, comment: "選択画面に出す名前。")
        case .cyan: String(localized: "シアン", bundle: .module, comment: "選択画面に出す名前。")
        case .brown: String(localized: "ブラウン", bundle: .module, comment: "選択画面に出す名前。")
        case .gray: String(localized: "グレー", bundle: .module, comment: "選択画面に出す名前。")
        case .monochrome: String(localized: "モノトーン", bundle: .module, comment: "選択画面に出す名前。")
        }
    }
}
