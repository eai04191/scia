public import CoreGraphics

/// 一覧の続きをどの位置まで近づいたら読み込むかを判定する。末尾の読み込み（`FeedTimelineModel.approachEnd()`など`approachEnd()`を持つ全一覧）と
/// ギャップ（`FeedTimelineModel.approachGap(_:from:)`）の両方を扱う。読み込みタイミングがUIによって変わらないよう、iOSとmacOSで共通のロジックを使う。
/// どの行を既読として通知するかは`ReadVisibility`が判定する。
public enum TimelineLoadTrigger {
    /// 末尾から何行手前に入ったら、古い投稿を読み始めるか。
    public static let endThreshold = 10

    /// 行が新しく画面に出たときに呼び出し、末尾に近ければtrueを返す。trueの場合は`approachEnd()`を呼ぶ（読み込み中に呼んでも一覧側で重複読み込みは防がれる）。
    /// 続きを読み終えた直後には呼び直さない。行を増やさない応答が続くと、リクエストを送り続けてしまうため。
    /// プロフィールのヘッダーのように、投稿ではないものを一覧の先頭に行として並べるUIでは、その行が出たときには呼ばない。投稿が少ないと、先頭の行もいつも末尾に近いことになるため。
    /// - Parameters:
    ///   - index: 表示した行の一覧内インデックス。ギャップや読み込み中行も1行として数える。
    ///   - count: 一覧の総行数。
    public static func isApproachingEnd(displaying index: Int, count: Int) -> Bool {
        index >= count - endThreshold
    }

    /// ユーザーが一覧をスクロールしている方向。
    public enum ScrollDirection: Sendable {
        /// 上方向へスクロールしている（新しい投稿側へ向かっている）。
        case towardNewer
        /// 下方向へスクロールしている（古い投稿側へ向かっている）。
        case towardOlder
    }

    /// 表示領域から`TuningCatalog.gapAutoLoadDistance`（表示領域の高さに対する倍率）の範囲内に入ったギャップと読み込み方向を、渡された順に返す。
    /// 各要素を`approachGap(_:from:)`に渡す。スクロール時およびデータ更新時に呼び出す（読み込み中のギャップは渡さない）。
    ///
    /// スクロール中は、上方向なら下の投稿に続く古い側から、下方向なら上の投稿に続く新しい側から読み込む。
    /// 停止中は、表示領域の中央より上にあれば古い側から、下にあれば新しい側から読み込む
    /// （停止後の再接続などで生じたギャップに前回のスクロール方向を適用すると、閲覧中投稿の反対側をアンカーにしてしまうため）。
    /// - Parameters:
    ///   - gaps: ギャップ行のIDとフレーム。
    ///   - visibleRect: 表示領域の矩形。ナビゲーションバー等に隠れている部分は除外して渡す。
    ///   - scrollDirection: ドラッグ中および慣性スクロール中は最後のスクロール方向、停止中ならnil。
    ///     方向はcontentOffsetの増減ではなくユーザーのジェスチャー方向から取得する（上方向へのスクロール時は、推定高さから実寸へ確定した行の分だけスクロール位置が補正され、オフセットが逆向きにも動くため）。
    @MainActor
    public static func approachingGaps<ID>(
        _ gaps: [(id: ID, frame: CGRect)],
        in visibleRect: CGRect,
        scrollDirection: ScrollDirection?,
        tuning: TuningStore
    ) -> [(id: ID, direction: TimelineStore.GapDirection)] {
        let distance = tuning.value(of: TuningCatalog.gapAutoLoadDistance) * visibleRect.height
        let zone = visibleRect.insetBy(dx: 0, dy: -distance)
        return gaps.filter { $0.frame.intersects(zone) }.map { gap in
            let direction: TimelineStore.GapDirection = switch scrollDirection {
            case .towardNewer: .fromOlder
            case .towardOlder: .fromNewer
            case nil: gapDirection(for: gap.frame, in: visibleRect)
            }
            return (gap.id, direction)
        }
    }

    /// ギャップ行の表示位置から決めた、読み込み方向。ユーザーがギャップ行を選択したときに`selectGap(_:from:)`へ渡す。
    /// 表示領域の中央より上にあれば古い側から、下にあれば新しい側から読み込み、中央にある投稿の側をアンカーにする。
    /// - Parameters:
    ///   - frame: ギャップ行のフレーム。
    ///   - visibleRect: `approachingGaps(_:in:scrollDirection:tuning:)`に渡すものと同じ矩形。
    public static func gapDirection(for frame: CGRect, in visibleRect: CGRect) -> TimelineStore.GapDirection {
        frame.midY < visibleRect.midY ? .fromOlder : .fromNewer
    }
}
