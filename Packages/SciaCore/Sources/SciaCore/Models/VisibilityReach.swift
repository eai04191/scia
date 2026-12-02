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
        if self == other { return .same }
        guard let left = Self.reach(self), let right = Self.reach(other) else { return .incomparable }
        if left == right { return .same }
        if Self.isNarrower(left, than: right) { return .narrower }
        if Self.isNarrower(right, than: left) { return .wider }
        return .incomparable
    }

    /// 返信先と同じ相手に届けるための公開範囲。Mastodonの4つに置き換えると、返信先と違う相手に届く。
    /// Sciaが意味を知らない値も、どこまで届くか分からないので、ここに入れる。
    public var keepsReplyAudience: Bool {
        switch self {
        case .public, .unlisted, .private, .direct: false
        case .unknown: true
        case .custom(let custom):
            switch custom {
            case .publicUnlisted, .login: false
            case .mutual, .circle, .limited, .personal, .external, .unleakable, .local, .list: true
            }
        }
    }

    /// 比べるときの位置。Sciaが意味を知らない値は、どれとも比べないのでnil。
    private static func reach(_ visibility: Status.Visibility) -> Reach? {
        switch visibility {
        case .public: .public
        case .unlisted: .unlisted
        case .private: .private
        case .direct: .direct
        case .unknown: nil
        case .custom(let custom):
            switch custom {
            case .publicUnlisted: .publicUnlisted
            case .login: .login
            case .mutual: .mutual
            // kmyblueはサークルを`circle`で受け付け、`limited`で返すので、同じものとして比べる。
            case .circle, .limited: .limited
            case .personal: .personal
            case .external: .external
            case .unleakable: .unleakable
            case .local: .local
            case .list: .list
            }
        }
    }

    private enum Reach: Hashable {
        case `public`, publicUnlisted, login, unlisted, local, `private`, mutual, limited, list, unleakable, direct, personal, external

        /// すぐ広い側にある公開範囲。各実装のソースにある届く相手と、公開タイムラインに出るかから決める。
        /// 載せていない組み合わせは比べられない。
        /// - ローカル公開（kmyblue）は、ひかえめな公開と同じ相手に届き、ローカルタイムラインにも出る
        /// - ログインユーザーのみ（kmyblue）は、ほかのサーバーへはフォロワーに届け、ログインしている人にだけ見せる
        /// - ローカル（Akkoma、Pleroma）は、このサーバーの人にだけ届き、ローカルタイムラインに出る
        /// - 相互フォロー（kmyblue、Fedibird）は、フォロワーのうち相互フォローの人にだけ届く
        /// - 限定公開（hexadon）は、このサーバーの、投稿者がフォローしている人にだけ届く
        /// - メンションした相手のみは、宛先に書いた相手にしか届かないので、Mastodonと同じく、自分限定のほかのどれより狭いものとして扱う
        var wider: [Reach] {
            switch self {
            case .public: []
            case .publicUnlisted, .login: [.public]
            case .unlisted, .local: [.publicUnlisted]
            case .private: [.unlisted, .login]
            case .mutual: [.private]
            // サークル、リスト、限定公開は、届く相手を絞った投稿で、ひかえめな公開（だれでも読め、公開タイムラインに出ない）より狭い。
            case .limited, .list: [.unlisted]
            case .unleakable: [.local, .unlisted]
            case .direct: [.mutual, .limited, .unleakable, .local, .list]
            case .personal, .external: [.direct]
            }
        }
    }

    private static func isNarrower(_ narrow: Reach, than wide: Reach) -> Bool {
        var seen: Set<Reach> = []
        var pending = [narrow]
        while let reach = pending.popLast() {
            for next in reach.wider where seen.insert(next).inserted {
                if next == wide { return true }
                pending.append(next)
            }
        }
        return false
    }
}
