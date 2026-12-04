public import CoreGraphics

/// タイムラインのどの行を「表示中」として既読通知（`FeedTimelineModel.markRead(_:)`等）に渡すかを判定する。
/// 未読数とサーバー保存用の既読位置がこれで決まるため、iOSとmacOSで共通のロジックを使う。
public enum ReadVisibility {
    /// 既読を通知すべきかどうかを返す。非表示中（別タブ表示中や、メディアビューア・アプリ内Safariが前面にある状態）は通知しない。
    /// ウィンドウが非アクティブの間は、ユーザーがスクロールしたときのみ通知する。
    /// - Parameters:
    ///   - isShown: タイムラインがウィンドウに表示されており、他の画面で覆われていないかどうか。
    ///   - isWindowActive: ウィンドウがアクティブ（前面）かどうか。
    ///   - byUser: ユーザーのスクロール操作によって表示範囲が変わったかどうか。
    public static func shouldReport(isShown: Bool, isWindowActive: Bool, byUser: Bool) -> Bool {
        isShown && (isWindowActive || byUser)
    }

    /// 行の高さの半分以上が表示領域に入っているかを判定する。行が表示領域より高い場合は、表示領域の高さの半分以上を占めていれば表示中とみなす。
    /// - Parameters:
    ///   - frame: 行のフレーム。
    ///   - visibleRect: 表示領域の矩形。ナビゲーションバー等に隠れている部分は除外して渡す。
    public static func isVisible(_ frame: CGRect, in visibleRect: CGRect) -> Bool {
        let visibleHeight = frame.intersection(visibleRect).height
        return visibleHeight >= min(frame.height, visibleRect.height) / 2
    }

    /// `rows`のうち、`isVisible(_:in:)`がtrueとなる行のIDを渡された順に返す。
    public static func visibleIDs<ID>(of rows: [(id: ID, frame: CGRect)], in visibleRect: CGRect) -> [ID] {
        rows.filter { isVisible($0.frame, in: visibleRect) }.map(\.id)
    }
}
