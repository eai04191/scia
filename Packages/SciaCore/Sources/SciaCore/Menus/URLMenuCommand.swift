public import Foundation

/// ページのURLに対する共通項目（`URLMenuAction`）を選択したときの操作。コピー完了の通知方法、共有シートの起点、リンクの開き方は、メニューを表示する側で決める。
public enum URLMenuCommand: Equatable, Sendable {
    case copy(URL)
    case share(URL)
    /// メニュー項目とリンクブラウザの設定から決めた方法で開く。
    case open(URL, LinkBrowser)
}

extension URLMenuAction {
    /// メニュー項目を生成する。`url`がないか、指定された開く方法で開けなければ、無効状態で並べる。
    /// - Parameters:
    ///   - title: 既定タイトルの代わりに表示するタイトル。投稿メニューでユーザー関連項目をサブメニューにせず並べる際に使う。
    ///   - linkBrowser: リンクを開くブラウザの設定。メニュー生成時の値で決める。
    public func node(title: String? = nil, url: URL?, linkBrowser: LinkBrowser) -> MenuNode<URLMenuCommand> {
        .action(title ?? self.title, icon: .symbol(symbolName), command(url: url, linkBrowser: linkBrowser))
    }

    /// 選択したときの操作。無効ならnil。
    public func command(url: URL?, linkBrowser: LinkBrowser) -> URLMenuCommand? {
        guard let url else { return nil }
        switch self {
        case .copyLink:
            return .copy(url)
        case .share:
            return .share(url)
        case .openInBrowser, .openInDefaultBrowser, .openInAppSafari:
            return browser(for: url, following: linkBrowser).map { .open(url, $0) }
        }
    }
}
