/// タイムラインの行の並びを変える原因。行を消す動きを見せるかを、これで決める（docs/vision.mdの「タイムラインの動き」）。
/// 並びを変える入口はどれも既定値なしで受け取り、呼ぶ側に、どちらの変化かを決めさせる。
public enum TimelineChangeCause: Sendable, Equatable {
    /// 使う人がその行に行った操作の結果（フォローリクエストの承認、投稿の削除など）。消える行を閉じる動きで消す。
    case userAction
    /// 使う人の操作によらない変化（ストリーミング、読み込み、フィルター、再接続の補完など）。動かさずに、読んでいる行の位置を保つ。
    case background

    /// 消える行を、閉じる動きで消すか。
    public var animatesRemoval: Bool { self == .userAction }
}
