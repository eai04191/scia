import Foundation

/// アプリ内のSafariのシートのグラバーの読み上げ。
public enum InAppBrowserSheetTexts {
    public static let grabber = String(localized: "シートグラバー", bundle: .module)

    /// - Parameter isCollapsed: シートを折りたたんでいる。
    public static func grabberValue(isCollapsed: Bool) -> String {
        isCollapsed ? String(localized: "折りたたまれました", bundle: .module) : String(localized: "広げられました", bundle: .module)
    }
}

/// 投稿を再読み込みしたAPI応答のJSONを表示する画面の文言。タイトルは、開く項目の名前（`StatusMenuItem.apiResponse`）を使う。
public enum APIResponseTexts {
    public static let copy = String(localized: "コピー", bundle: .module)
    public static let loadFailure = String(localized: "APIの応答を読み込めませんでした", bundle: .module)
    public static let retry = String(localized: "再試行", bundle: .module)
}
