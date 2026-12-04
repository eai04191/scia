/// 投稿欄でリンクにタイトルを付けるときのチップ。カタログでも同じ文言を並べるため、投稿欄の外から作れるようにする。
extension Notice {
    /// タイトルを付けられなかった。選択し直せば済むので、数秒で消えるチップで通知する。読めなかったときは、選択すると理由を表示する。
    public static func linkTitleFailed(_ failure: LinkTitleFailure, showReason: @escaping @MainActor () -> Void) -> Notice {
        switch failure {
        case .unreadable: Notice(id: "compose.linkTitle", kind: .failure, title: failure.title, action: .disclosure(hint: "理由を見られます。", handler: showReason))
        case .noTitle: Notice(id: "compose.linkTitle", kind: .failure, title: failure.title)
        }
    }
}

/// リンクにタイトルを付けられなかった理由。
public enum LinkTitleFailure {
    /// 通信失敗や、読み込み中にタイムアウトしたとき。
    case unreadable(any Error)
    /// ページを読めたが、タイトルがなかったか空だった。
    case noTitle

    /// チップと「操作の状況」に表示するエラー内容。
    public var title: String {
        switch self {
        case .unreadable: "タイトルを読み込めませんでした"
        case .noTitle: "ページにタイトルがありませんでした"
        }
    }
}
