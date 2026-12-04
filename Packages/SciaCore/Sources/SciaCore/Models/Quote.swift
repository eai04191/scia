/// 投稿の中の引用。見せ方は`docs/quote.md`。
///
/// 投稿の`quote`は`Quote`で、引用元の投稿をそのまま持つ。引用元の投稿の`quote`は`ShallowQuote`で、引用元のIDだけを持つ。
/// どちらも同じキーで返されるため、1つの型でデコードする。
/// https://docs.joinmastodon.org/entities/Quote/
/// https://docs.joinmastodon.org/entities/ShallowQuote/
///
/// Fedibirdは、投稿の`quote`に引用元の投稿そのものを入れ、`state`を持たない。届いた形式を判別して同じ型にデコードする（`docs/quote.md`の「Fedibirdの形」）。
/// fedibird/mastodonの`app/serializers/rest/status_serializer.rb`
public struct Quote: Codable, Hashable, Sendable {
    /// 引用を表示できるかどうか。
    public enum State: Hashable, Sendable {
        /// 引用元の投稿者がまだ承認していない。
        case pending
        /// 承認済みで表示できる。
        case accepted
        /// 引用元の投稿者が拒否した。
        case rejected
        /// 一度承認した後で、引用元の投稿者が取り消した。
        case revoked
        /// 引用元の投稿が削除された。
        case deleted
        /// 閲覧権限がない。未知の値もこれとして扱う（API仕様に従う）。
        case unauthorized
        /// 引用元の投稿者をブロックしている。
        case blockedAccount
        /// 引用元の投稿者のドメインをブロックしている。
        case blockedDomain
        /// 引用元の投稿者をミュートしている。
        case mutedAccount

        /// API上の`state`文字列。未知の値からデコードしたものは`unauthorized`になる。
        public var rawValue: String {
            switch self {
            case .pending: "pending"
            case .accepted: "accepted"
            case .rejected: "rejected"
            case .revoked: "revoked"
            case .deleted: "deleted"
            case .unauthorized: "unauthorized"
            case .blockedAccount: "blocked_account"
            case .blockedDomain: "blocked_domain"
            case .mutedAccount: "muted_account"
            }
        }

        init(rawValue: String) {
            self = switch rawValue {
            case "pending": .pending
            case "accepted": .accepted
            case "rejected": .rejected
            case "revoked": .revoked
            case "deleted": .deleted
            case "blocked_account": .blockedAccount
            case "blocked_domain": .blockedDomain
            case "muted_account": .mutedAccount
            default: .unauthorized
            }
        }
    }

    /// サーバーから受信したままの`state`文字列。
    public let rawState: String
    private let quotedStatusBox: StatusBox?
    /// `ShallowQuote`で届いた、引用元の投稿のID。`Quote`で届いたときは、引用元の投稿のIDを返す。
    public let quotedStatusID: Status.ID?

    public var state: State { State(rawValue: rawState) }

    /// 引用元の投稿。`ShallowQuote`で届いたときと、表示できない`state`ではnil。
    public var quotedStatus: Status? { quotedStatusBox?.value }

    public init(state: String, quotedStatus: Status? = nil, quotedStatusID: Status.ID? = nil) {
        rawState = state
        quotedStatusBox = quotedStatus.map(StatusBox.init)
        self.quotedStatusID = quotedStatusID ?? quotedStatus?.id
    }

    /// 承認待ちだった引用を、再取得した`fresh`の内容に揃える。
    /// 引用元の中の引用だけが承認待ちなら、引用元自体はローカルの状態を保持したまま、中の引用だけを差し替える。
    /// 再取得している間にカード上で行ったお気に入り操作などを、再取得時の古い内容で戻さないため。引用そのものの状態が変わっていたら、まるごと差し替える。
    func adoptingRefreshed(_ fresh: Quote) -> Quote {
        guard state == fresh.state, state != .pending, let shown = quotedStatus else { return fresh }
        guard let source = fresh.quotedStatus, source.id == shown.id, let nested = source.quote else { return self }
        return Quote(state: rawState, quotedStatus: shown.replacingQuote(nested), quotedStatusID: quotedStatusID)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard container.contains(.state) else {
            let quoted = try Status(from: decoder)
            // Fedibirdは、引用元の人をミュートかブロックしているか、ブロックされているかを、1つの真偽値にまとめて返す。
            let isMuted = (try? decoder.container(keyedBy: FedibirdKeys.self).decodeIfPresent(Bool.self, forKey: .quoteMuted)) ?? false
            rawState = (isMuted ? State.mutedAccount : .accepted).rawValue
            quotedStatusBox = StatusBox(quoted)
            quotedStatusID = quoted.id
            return
        }
        rawState = try container.decode(String.self, forKey: .state)
        // 引用元の投稿がデコードできなくても、引用自体の存在は保持し、表示できない状態の表示にする。
        quotedStatusBox = container.decodeLossyIfPresent(StatusBox.self, forKey: .quotedStatus)
        quotedStatusID = (try? container.decodeIfPresent(String.self, forKey: .quotedStatusId)) ?? quotedStatusBox?.value.id
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(rawState, forKey: .state)
        try container.encodeIfPresent(quotedStatusBox, forKey: .quotedStatus)
        try container.encodeIfPresent(quotedStatusID, forKey: .quotedStatusId)
    }

    private enum CodingKeys: String, CodingKey {
        case state, quotedStatus, quotedStatusId
    }

    private enum FedibirdKeys: String, CodingKey {
        case quoteMuted
    }
}
