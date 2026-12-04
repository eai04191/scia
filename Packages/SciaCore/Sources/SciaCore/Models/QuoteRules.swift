/// サーバー実装ごとの引用の仕様。引用できるかの判定方法、リクエストの送信形式、取り消し可否がサーバー実装によって異なる。
/// 違いはここに集約し、呼び出し側はサーバーの種類を意識せずこの型を参照する。仕様は`docs/quote.md`の「Fedibirdの形」と「PleromaとAkkomaの形」。
public enum QuoteRules: Hashable, Sendable {
    /// Mastodon形式。引用できるかは投稿の`quote_approval`で返される。
    /// https://docs.joinmastodon.org/client/quotes/
    case mastodon
    /// Fedibird形式。承認の仕組みがなく、公開または未収載の投稿だけを引用できる。
    /// fedibird/mastodonの`app/models/status.rb`の`quote_visibility`の検証
    case fedibird
    /// PleromaとAkkomaの形式。承認の仕組みがなく、公開、未収載、連合なし（Akkomaではローカル）の投稿と、自分のフォロワー限定の投稿を引用できる。
    /// pleroma/pleromaの`lib/pleroma/web/common_api/activity_draft.ex`の`can_quote?`と、AkkomaGang/akkomaの同じファイルの`can_quote`
    case pleroma

    /// 自分が`status`を引用できるか。ブーストなら元の投稿で判定する。引用に対応していないサーバーの投稿ではnil。
    /// - Parameter myAccountID: 自分のアカウントのID。PleromaとAkkomaの形式で、自分のフォロワー限定投稿を判定するために使う。
    public func availability(of status: Status, myAccountID: String?) -> QuoteAvailability? {
        let target = status.displayed
        switch self {
        case .mastodon:
            return target.quoteApproval?.availability
        case .fedibird:
            switch target.visibility {
            case .public, .unlisted: return .automatic
            case .private, .direct, .custom, .unknown: return .denied(followersOnly: false)
            }
        case .pleroma:
            switch target.visibility {
            case .public, .unlisted, .custom(.local): return .automatic
            case .private where target.account.id == myAccountID: return .automatic
            case .private, .direct, .custom, .unknown: return .denied(followersOnly: false)
            }
        }
    }

    /// 投稿するときに、引用元のIDを入れるパラメーターの名前。
    var quotedStatusParameter: String {
        switch self {
        case .mastodon, .pleroma: "quoted_status_id"
        case .fedibird: "quote_id"
        }
    }

    /// 自分の投稿への引用を、あとから取り消せるか。
    public var canRevoke: Bool {
        switch self {
        case .mastodon: true
        case .fedibird, .pleroma: false
        }
    }
}
