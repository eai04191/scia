/// 2つの公開範囲の、届く範囲の比べた結果（docs/custom-visibility.mdの「届く範囲を比べる」）。
public enum ReachComparison: Hashable, Sendable {
    case same
    /// 左のほうが狭い。
    case narrower
    /// 左のほうが広い。
    case wider
    /// どちらが狭いとも言えない。どちらを選んでも、どこかで範囲が広がる。
    case incomparable
}

extension Status.Visibility {
    /// `other`と比べた、届く範囲。
    public func compareReach(to other: Status.Visibility) -> ReachComparison {
        let left = Self.reachKey(self)
        let right = Self.reachKey(other)
        if left == right { return .same }
        if Self.isNarrower(left, than: right) { return .narrower }
        if Self.isNarrower(right, than: left) { return .wider }
        return .incomparable
    }

    /// 返信先と同じ相手に届けるための公開範囲。Mastodonの4つに置き換えると、返信先と違う相手に届く。
    /// Sciaが意味を知らない値も、どこまで届くか分からないので、ここに入れる。
    public var keepsReplyAudience: Bool {
        guard case .other(let rawValue) = self else { return false }
        return !["public_unlisted", "login"].contains(rawValue)
    }

    /// 比べるときの名前。kmyblueはサークルを`circle`で受け付け、`limited`で返すので、同じものとして比べる。
    private static func reachKey(_ visibility: Status.Visibility) -> String {
        visibility.rawValue == "circle" ? "limited" : visibility.rawValue
    }

    /// すぐ広い側にある公開範囲。各実装のソースにある届く相手と、公開タイムラインに出るかから決める。
    /// 載せていない組み合わせは比べられない。Sciaが意味を知らない値は、どれとも比べない。
    /// - ローカル公開（kmyblue）は、ひかえめな公開と同じ相手に届き、ローカルタイムラインにも出る
    /// - ログインユーザーのみ（kmyblue）は、ほかのサーバーへはフォロワーに届け、ログインしている人にだけ見せる
    /// - ローカル（Akkoma、Pleroma）は、このサーバーの人にだけ届き、ローカルタイムラインに出る
    /// - 相互フォロー（kmyblue、Fedibird）は、フォロワーのうち相互フォローの人にだけ届く
    /// - 限定公開（hexadon）は、このサーバーの、投稿者がフォローしている人にだけ届く
    /// - メンションした相手のみは、宛先に書いた相手にしか届かないので、Mastodonと同じく、自分限定のほかのどれより狭いものとして扱う
    private static let wider: [String: Set<String>] = [
        "public_unlisted": ["public"],
        "login": ["public"],
        "unlisted": ["public_unlisted"],
        "local": ["public_unlisted"],
        "private": ["unlisted", "login"],
        "mutual": ["private"],
        // サークル、リスト、限定公開は、届く相手を絞った投稿で、ひかえめな公開（だれでも読め、公開タイムラインに出ない）より狭い。
        "limited": ["unlisted"],
        "list": ["unlisted"],
        "unleakable": ["local", "unlisted"],
        "direct": ["mutual", "limited", "unleakable", "local", "list"],
        "personal": ["direct"],
        "external": ["direct"],
    ]

    private static func isNarrower(_ narrow: String, than wide: String) -> Bool {
        var seen: Set<String> = []
        var pending = [narrow]
        while let key = pending.popLast() {
            for next in wider[key, default: []] where seen.insert(next).inserted {
                if next == wide { return true }
                pending.append(next)
            }
        }
        return false
    }
}
