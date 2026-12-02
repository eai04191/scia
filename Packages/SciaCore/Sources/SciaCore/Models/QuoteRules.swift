/// サーバーの引用の決まり。引用できるかの決め方、送り方、取り消せるかが、サーバーの実装で違う。
/// 違いはここに集め、使う側はサーバーの種類を見ずにここに聞く。決まりは`docs/quote.md`の「Fedibirdの形」と「PleromaとAkkomaの形」。
public enum QuoteRules: Hashable, Sendable {
    /// Mastodonの形。引用できるかは、投稿の`quote_approval`で届く。
    /// https://docs.joinmastodon.org/client/quotes/
    case mastodon
    /// Fedibirdの形。承認の仕組みがなく、公開か未収載の投稿だけを引用できる。
    /// fedibird/mastodonの`app/models/status.rb`の`quote_visibility`の検証
    case fedibird
    /// PleromaとAkkomaの形。承認の仕組みがなく、公開、未収載、連合なし（Akkomaではローカル）の投稿と、自分のフォロワーのみの投稿を引用できる。
    /// pleroma/pleromaの`lib/pleroma/web/common_api/activity_draft.ex`の`can_quote?`と、AkkomaGang/akkomaの同じファイルの`can_quote`
    case pleroma

    /// 自分が`status`を引用できるか。ブーストなら元の投稿で決める。引用に対応していないサーバーの投稿ではnil。
    /// - Parameter myAccountID: 自分のアカウントのID。PleromaとAkkomaの形で、自分のフォロワーのみの投稿を見分けるのに使う。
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
