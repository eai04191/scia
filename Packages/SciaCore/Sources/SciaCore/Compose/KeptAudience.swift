/// 書いたものが残ったまま、返信先か引用元か、書いているアカウントが替わったときに引き継ぐ範囲。書いたものがなくなったら忘れる。
/// 選んだものとしては扱わず、替えた先の既定が届くまで投稿させない。決まりはdocs/custom-visibility.mdの「書きかけの投稿欄」にある。
struct KeptAudience {
    struct Limit {
        let visibility: Status.Visibility
        let destination: AudienceDestination?

        /// 限定投稿への返信の範囲。返信先と組でだけ使え、公開範囲のメニューにはない。
        var isReplyOnly: Bool { visibility == .custom(.limited) && destination == nil }
    }

    /// 選び直すまで、これより広い範囲にしない。
    var limit: Limit?
    /// 選び直すまで、未選択のままにする。
    var isUnselected = false
    /// オフにするまで、ローカル限定のままにする。
    var isLocalOnly = false

    var isEmpty: Bool { !hasRange && !isLocalOnly }
    /// 公開範囲を引き継いでいる。
    var hasRange: Bool { limit != nil || isUnselected }

    /// 公開範囲を選び直した。
    mutating func forgetRange() {
        limit = nil
        isUnselected = false
    }
}
