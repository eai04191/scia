public import Foundation

public struct Status: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let createdAt: Date
    public let account: Account
    /// Mastodonが返すHTML文字列。リッチテキストへの変換は表示層で行う。
    public let content: String
    public let spoilerText: String
    /// 投稿した人が選んだ本文の言語（ISO 639-1の2文字）。選ばれていなければnil。
    public let language: String?
    /// 連合で使う投稿のID（ActivityPubのID）。ほかのサーバーでこの投稿を探すときに使う。開くページとは限らないため、ブラウザでは開かない。
    /// Mastodonは必ず返すが、返さない実装でも本文は読めるため、なければnilにする。
    public let uri: String?
    public let url: URL?
    public let mentions: [Mention]
    public let tags: [Tag]
    /// 本文と注意書きで使われるカスタム絵文字。
    public let emojis: [CustomEmoji]
    public let mediaAttachments: [MediaAttachment]
    /// 添付ファイルを閲覧注意として隠す。
    public let sensitive: Bool
    /// 公開範囲。kmyblueとFedibirdは独自の公開範囲を`visibility`では置き換えて返し、本当の値を`visibility_ex`に入れるので、そちらを読む（docs/custom-visibility.md）。
    public let visibility: Visibility
    /// kmyblueの限定投稿の種別（`limited_scope`）。返さないサーバーと、限定投稿でない投稿ではnil。
    public let limitedScope: LimitedScope?
    /// glitch-socとHometownの、ほかのサーバーへ配送しない投稿か（`local_only`）。返さないサーバーではnil。
    public let localOnly: Bool?
    /// Fedibirdの`circle_id`。項目がなければnil。
    public let circleID: CircleID?
    /// Pleromaの、リスト宛ての投稿のリストのID（`pleroma.list_id`）。自分の投稿でだけ返る。
    public let pleromaListID: String?
    /// 返信先の投稿のID。
    public let inReplyToId: String?
    /// 返信先の投稿を書いた人のID。
    public let inReplyToAccountId: String?
    /// 投票。投票したときと再読み込みしたときに、サーバーの結果で差し替える。
    public private(set) var poll: Poll?
    /// 本文のリンク先から作ったカード。サーバーは投稿を配信してからカードを付けるため、後から取り直して差し替えることがある。
    public private(set) var card: PreviewCard?
    /// 引用。引用していなければnil。
    public private(set) var quote: Quote?
    /// 誰が引用できるかと、自分が引用できるか。引用に対応していないサーバーではnil。
    public private(set) var quoteApproval: QuoteApproval?
    /// 一致した自分のフィルター。ログインせずに読んだときや、Mastodon 4.0より前のサーバーでは返らないため、無ければ空にする。
    /// ブーストでは、サーバーは元の投稿と同じ結果をブーストにも付ける。
    public private(set) var filtered: [FilterResult]
    /// 最後に編集した日時。編集していなければnil。
    public let editedAt: Date?
    /// 自分がお気に入りに登録している。
    public private(set) var favourited: Bool
    /// 自分がブーストしている。
    public private(set) var reblogged: Bool
    /// 自分がブックマークしている。
    public private(set) var bookmarked: Bool
    /// 自分がこの投稿の会話をミュートし、その会話の通知を受け取らないようにしている。
    public private(set) var muted: Bool
    /// 自分がこの投稿をプロフィールに固定している。サーバーは固定できる自分の投稿でだけ返すため、なければfalseにする。
    public private(set) var pinned: Bool
    public private(set) var favouritesCount: Int
    public private(set) var reblogsCount: Int
    /// 認められた引用の数。引用に対応していないサーバーでは0。
    public private(set) var quotesCount: Int
    /// 絵文字のリアクション。Fedibirdの形で、返さないサーバーでは空。出すかはサーバーが対応しているかで決める（docs/emoji-reaction.md）。
    public private(set) var emojiReactions: [EmojiReaction]
    /// この投稿が参照している投稿のID。Fedibirdの拡張（`status_reference_ids`）で、返さないサーバーでは空。引用元も参照として入る。
    public let referenceIDs: [Status.ID]
    public let repliesCount: Int
    /// ブーストの場合、ブーストされた元の投稿。構造体は自分自身を直接持てないため、参照型の`StatusBox`に入れる。
    private var reblogBox: StatusBox?

    public init(
        id: String,
        createdAt: Date,
        account: Account,
        content: String,
        spoilerText: String,
        language: String? = nil,
        uri: String? = nil,
        url: URL?,
        mentions: [Mention] = [],
        tags: [Tag] = [],
        emojis: [CustomEmoji] = [],
        mediaAttachments: [MediaAttachment] = [],
        sensitive: Bool = false,
        visibility: Visibility = .public,
        limitedScope: LimitedScope? = nil,
        localOnly: Bool? = nil,
        circleID: CircleID? = nil,
        pleromaListID: String? = nil,
        inReplyToId: String? = nil,
        inReplyToAccountId: String? = nil,
        poll: Poll? = nil,
        card: PreviewCard? = nil,
        quote: Quote? = nil,
        quoteApproval: QuoteApproval? = nil,
        filtered: [FilterResult] = [],
        editedAt: Date? = nil,
        favourited: Bool = false,
        reblogged: Bool = false,
        bookmarked: Bool = false,
        muted: Bool = false,
        pinned: Bool = false,
        favouritesCount: Int = 0,
        reblogsCount: Int = 0,
        quotesCount: Int = 0,
        emojiReactions: [EmojiReaction] = [],
        referenceIDs: [Status.ID] = [],
        repliesCount: Int = 0,
        reblog: Status? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.account = account
        self.content = content
        self.spoilerText = spoilerText
        self.language = language
        self.uri = uri
        self.url = url
        self.mentions = mentions
        self.tags = tags
        self.emojis = emojis.owned(by: account.emojiDomain)
        self.mediaAttachments = mediaAttachments
        self.sensitive = sensitive
        self.visibility = visibility
        self.limitedScope = limitedScope
        self.localOnly = localOnly
        self.circleID = circleID
        self.pleromaListID = pleromaListID
        self.inReplyToId = inReplyToId
        self.inReplyToAccountId = inReplyToAccountId
        self.poll = poll?.owned(by: account.emojiDomain)
        self.card = card
        self.quote = quote
        self.quoteApproval = quoteApproval
        self.filtered = filtered
        self.editedAt = editedAt
        self.favourited = favourited
        self.reblogged = reblogged
        self.bookmarked = bookmarked
        self.muted = muted
        self.pinned = pinned
        self.favouritesCount = favouritesCount
        self.reblogsCount = reblogsCount
        self.quotesCount = quotesCount
        self.emojiReactions = emojiReactions
        self.referenceIDs = referenceIDs
        self.repliesCount = repliesCount
        reblogBox = reblog.map(StatusBox.init)
    }

    /// 自分の操作を表す項目と件数は、ログインせずに読んだときや、サーバーの実装によっては返らないため、無ければ既定値にする。
    /// URLと、メンションなどの配列も、サーバーによって空や欠落で返るため、URLはnil、配列は空にする。
    /// 投票、カード、引用、引用可否、編集日時は、デコードできなくても本文は読めるため、失敗時はログに記録してnilにする。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        account = try container.decode(Account.self, forKey: .account)
        content = try container.decode(String.self, forKey: .content)
        spoilerText = try container.decode(String.self, forKey: .spoilerText)
        language = try container.decodeIfPresent(String.self, forKey: .language)
        uri = container.decodeLossyIfPresent(String.self, forKey: .uri)
        url = container.decodeURL(.destination, forKey: .url)
        mentions = try container.decodeLossyArray(Mention.self, forKey: .mentions)
        tags = try container.decodeLossyArray(Tag.self, forKey: .tags)
        emojis = try container.decodeLossyArray(CustomEmoji.self, forKey: .emojis).owned(by: account.emojiDomain)
        mediaAttachments = try container.decodeLossyArray(MediaAttachment.self, forKey: .mediaAttachments)
        sensitive = try container.decode(Bool.self, forKey: .sensitive)
        let extensionKeys = try decoder.container(keyedBy: VisibilityExtensionKeys.self)
        visibility = try extensionKeys.decodeIfPresent(Visibility.self, forKey: .visibilityEx)
            ?? container.decodeIfPresent(Visibility.self, forKey: .visibility) ?? .public
        limitedScope = container.decodeLossyIfPresent(LimitedScope.self, forKey: .limitedScope)
        localOnly = container.decodeLossyIfPresent(Bool.self, forKey: .localOnly)
        circleID = container.contains(.circleID) ? CircleID(container: container, key: .circleID) : nil
        let pleromaKeys = try? decoder.container(keyedBy: OtherReactionCodingKeys.self)
            .nestedContainer(keyedBy: PleromaKeys.self, forKey: .pleroma)
        pleromaListID = pleromaKeys.flatMap { CircleID.lossyString(in: $0, key: .listId) }
            ?? CircleID.lossyString(in: container, key: .pleromaListID)
        inReplyToId = try container.decodeIfPresent(String.self, forKey: .inReplyToId)
        inReplyToAccountId = try container.decodeIfPresent(String.self, forKey: .inReplyToAccountId)
        poll = container.decodeLossyIfPresent(Poll.self, forKey: .poll)?.owned(by: account.emojiDomain)
        card = container.decodeLossyIfPresent(PreviewCard.self, forKey: .card)
        // Fedibirdは、引用元の投稿の`quote`をいつもnullにし、引用元のIDだけを`quote_id`に残す。
        // Pleromaは同じ形を`pleroma.quote`と`pleroma.quote_id`で返す。
        quote = container.decodeLossyIfPresent(Quote.self, forKey: .quote)
            ?? (try? decoder.container(keyedBy: FedibirdKeys.self).decodeIfPresent(String.self, forKey: .quoteId))
            .map { Quote(state: Quote.State.accepted.rawValue, quotedStatusID: $0) }
            ?? pleromaKeys?.decodeLossyIfPresent(Quote.self, forKey: .quote)
            ?? (try? pleromaKeys?.decodeIfPresent(String.self, forKey: .quoteId))
            .map { Quote(state: Quote.State.accepted.rawValue, quotedStatusID: $0) }
        // 自分の操作を表す項目がなければ、未ログインユーザー向けの形式（公開とハッシュタグのストリーミング）で届いたもので、
        // `current_user`が自分について決めた値ではない。
        let isRenderedForViewer = container.contains(.favourited)
        quoteApproval = container.decodeLossyIfPresent(QuoteApproval.self, forKey: .quoteApproval)
            .map { isRenderedForViewer ? $0 : $0.forAnonymousViewer() }
        filtered = try container.decodeLossyArray(FilterResult.self, forKey: .filtered)
        editedAt = container.decodeLossyIfPresent(Date.self, forKey: .editedAt)
        favourited = try container.decodeIfPresent(Bool.self, forKey: .favourited) ?? false
        reblogged = try container.decodeIfPresent(Bool.self, forKey: .reblogged) ?? false
        bookmarked = try container.decodeIfPresent(Bool.self, forKey: .bookmarked) ?? false
        muted = try container.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        favouritesCount = try container.decodeCountIfPresent(forKey: .favouritesCount) ?? 0
        reblogsCount = try container.decodeCountIfPresent(forKey: .reblogsCount) ?? 0
        quotesCount = try container.decodeCountIfPresent(forKey: .quotesCount) ?? 0
        repliesCount = try container.decodeCountIfPresent(forKey: .repliesCount) ?? 0
        // FedibirdとAkkomaは`emoji_reactions`、ChuckyaとFirefishの形のサーバーは`reactions`、Pleromaは`pleroma.emoji_reactions`で返す（docs/emoji-reaction.md）。
        let otherKeys = try decoder.container(keyedBy: OtherReactionCodingKeys.self)
        emojiReactions = if container.contains(.emojiReactions) {
            try container.decodeLossyArray(EmojiReaction.self, forKey: .emojiReactions)
        } else if otherKeys.contains(.reactions) {
            try otherKeys.decodeLossyArray(EmojiReaction.self, forKey: .reactions)
        } else if let pleroma = try? otherKeys.nestedContainer(keyedBy: OtherReactionCodingKeys.self, forKey: .pleroma) {
            try pleroma.decodeLossyArray(EmojiReaction.self, forKey: .emojiReactions)
        } else {
            []
        }
        referenceIDs = (try? container.decodeIfPresent([String].self, forKey: .referenceIDs)) ?? []
        reblogBox = try container.decodeIfPresent(StatusBox.self, forKey: .reblogBox)
    }

    public var reblog: Status? { reblogBox?.value }

    /// 画面に表示する投稿。ブーストなら元の投稿、そうでなければ自身。
    public var displayed: Status { reblog ?? self }

    /// ブーストした元の投稿を差し替えたもの。元の投稿が編集されたときに使う。
    /// - Parameter adoptsFilterResults: ブーストに付いたフィルターの結果も、`reblog`の結果にそろえる。
    ///   サーバーが結果を付け直した投稿で差し替えるときに使う。編集でフィルターに一致しなくなったのに、ブーストに残った前の結果で隠し続けないため。
    ///   お気に入りなどの部分的な更新では使わない。ストリーミングのブーストでは結果が外側にだけ付くことがあり、元の投稿の空の結果で消してしまうため。
    public func replacingReblog(with reblog: Status, adoptsFilterResults: Bool = false) -> Status {
        var status = self
        status.reblogBox = StatusBox(reblog)
        if adoptsFilterResults {
            status.filtered = reblog.filtered
        }
        return status
    }

    /// 絵文字のリアクションを差し替えたもの。
    func replacingEmojiReactions(_ emojiReactions: [EmojiReaction]) -> Status {
        var status = self
        status.emojiReactions = emojiReactions
        return status
    }

    /// 引用を差し替えたコピーを返す。取得後に届いた引用元の変化を反映するときに使う。
    public func replacingQuote(_ quote: Quote) -> Status {
        var status = self
        status.quote = quote
        return status
    }

    /// 引用許可設定と引用数を`other`に揃えたコピー。引用許可設定を変更したときのサーバー応答を反映するために使う。
    public func adoptingQuoteApproval(of other: Status) -> Status {
        var status = self
        status.quoteApproval = other.quoteApproval
        status.quotesCount = other.quotesCount
        return status
    }

    /// 引用数を`delta`だけ増減させたコピー。引用を取り消したときに、サーバーの結果を待たずに引用元へ反映するために使う。
    public func adjustingQuotesCount(by delta: Int) -> Status {
        var status = self
        status.quotesCount = max(quotesCount + delta, 0)
        return status
    }

    /// 名前とアイコンを決める、限定投稿の種別（docs/custom-visibility.mdの「読む」）。kmyblueは`limited_scope`で返す。
    /// Fedibirdは相互フォローの投稿を`limited`として保存し、`circle_id`に自分のアカウントのIDを入れるので、相互フォローとして扱う。
    public var displayedLimitedScope: LimitedScope? {
        if let limitedScope { return limitedScope }
        if visibility == .custom(.limited), case .id(let id) = circleID, id == account.id { return .mutual }
        return nil
    }

    /// 返信、編集、削除して再投稿を受け付ける投稿か。Fedibirdは外部コンテンツ（`external`）の投稿への返信、その公開範囲での投稿、その投稿の編集を断る。
    public var acceptsReplyAndRewrite: Bool {
        displayed.visibility != .custom(.external)
    }

    /// `accountID`のアカウントがブーストできるか。フォロワー限定は自分の投稿だけ、ダイレクトはできない。
    /// kmyblueのローカル公開とログインユーザーのみ、AkkomaとPleromaのローカルは、だれでもブーストできる（docs/custom-visibility.md）。
    public func canBeReblogged(by accountID: String) -> Bool {
        let target = displayed
        return switch target.visibility {
        case .public, .unlisted: true
        case .private: target.account.id == accountID
        case .direct, .unknown: false
        case .custom(let custom):
            switch custom {
            case .publicUnlisted, .login, .local: true
            case .mutual, .circle, .limited, .personal, .external, .unleakable, .list: false
            }
        }
    }

    /// お気に入りの状態を変えたもの。サーバーの結果を待たずに表示へ反映するために使う。
    public func settingFavourited(_ favourited: Bool) -> Status {
        guard favourited != self.favourited else { return self }
        var status = self
        status.favourited = favourited
        status.favouritesCount = max(favouritesCount + (favourited ? 1 : -1), 0)
        return status
    }

    /// お気に入りの状態と件数を`other`に揃えたもの。サーバーの応答のうち、その操作の結果だけを反映するために使う。
    public func adoptingFavourite(of other: Status) -> Status {
        var status = self
        status.favourited = other.favourited
        status.favouritesCount = other.favouritesCount
        return status
    }

    /// お気に入りと絵文字のリアクションを`other`に揃えたもの。お気に入りとリアクションの結果を応答に任せるサーバーで、どちらかの操作の結果を反映するときに使う。
    public func adoptingFavouriteAndEmojiReactions(of other: Status) -> Status {
        adoptingFavourite(of: other).replacingEmojiReactions(other.emojiReactions)
    }

    /// 投稿の行の高さに影響しない要素（お気に入り、ブースト、ブックマークの状態と、お気に入り、ブースト、引用の件数）のほかは、`other`と同じか。
    /// 同じ投稿なら`false`。ブーストなら、元の投稿のその要素も除いて比べる。
    /// タイムラインは、内容が変わった行を高さが変わるものとして下の行ごと動かして再描画する。ここに並べた要素だけが変わった行は、高さが変わらないので動かさずに再描画する。
    /// 高さを変えない要素を投稿に足したら、ここにも足す。足し忘れても、高さの変わらない行で下の行のスナップショットを撮るだけで、表示は変わらない。
    public func differsOnlyInFixedHeightParts(from other: Status) -> Bool {
        self != other && adoptingFixedHeightParts(of: other) == other
    }

    private func adoptingFixedHeightParts(of other: Status) -> Status {
        var status = self
        status.favourited = other.favourited
        status.reblogged = other.reblogged
        status.bookmarked = other.bookmarked
        status.favouritesCount = other.favouritesCount
        status.reblogsCount = other.reblogsCount
        status.quotesCount = other.quotesCount
        if let reblog, let otherReblog = other.reblog {
            status.reblogBox = StatusBox(reblog.adoptingFixedHeightParts(of: otherReblog))
        }
        return status
    }

    /// ブーストの状態と件数を`other`に揃えたもの。
    public func adoptingReblog(of other: Status) -> Status {
        var status = self
        status.reblogged = other.reblogged
        status.reblogsCount = other.reblogsCount
        return status
    }

    /// ブーストの状態を変えたもの。サーバーの結果を待たずに表示へ反映するために使う。
    public func settingReblogged(_ reblogged: Bool) -> Status {
        guard reblogged != self.reblogged else { return self }
        var status = self
        status.reblogged = reblogged
        status.reblogsCount = max(reblogsCount + (reblogged ? 1 : -1), 0)
        return status
    }

    /// 再取得した同じ投稿から、サーバーが後から生成する情報（`StatusRefreshNeeds`）を移したもの。
    /// 再取得中に編集が届いていた場合、再取得したのは編集前のバージョンであり、カードもそのバージョンのリンクのものなので、移さずにそのまま返す。
    /// 移すのは再取得の対象になっている情報だけ。ほかの情報は、再取得中に行った操作（引用元へのお気に入りなど）を巻き戻さないよう、そのままにする。
    public func adoptingRefreshed(of refetched: Status) -> Status {
        guard refetched.id == id, refetched.editedAt == editedAt else { return self }
        let needs = StatusRefreshNeeds(self)
        var status = self
        if needs.contains(.linkCard) { status.card = refetched.card }
        if needs.contains(.pendingQuote), let quote, let fresh = refetched.quote { status.quote = quote.adoptingRefreshed(fresh) }
        return status
    }

    /// 投票を、投票したときや再読み込みしたときのサーバーの結果に差し替えたもの。
    /// 待っている間に編集で投票が作り直されたり、選択肢が変わったりしていたら、結果は編集の前の投票のものなので、差し替えずにそのまま返す。
    /// Mastodonは、編集で選択肢を変えても投票のIDを変えないため、IDだけでは見分けられない。
    public func adoptingPoll(_ result: Poll) -> Status {
        guard let poll, poll.id == result.id, poll.hasSameChoices(as: result) else { return self }
        var status = self
        status.poll = result.owned(by: account.emojiDomain)
        return status
    }

    /// ブックマークの状態を変えたもの。サーバーの結果を待たずに表示へ反映するために使う。
    public func settingBookmarked(_ bookmarked: Bool) -> Status {
        var status = self
        status.bookmarked = bookmarked
        return status
    }

    /// ブックマークの状態を`other`に揃えたもの。
    public func adoptingBookmark(of other: Status) -> Status {
        settingBookmarked(other.bookmarked)
    }

    /// 会話のミュートの状態を変えたもの。サーバーの結果を待たずに表示へ反映するために使う。
    public func settingMuted(_ muted: Bool) -> Status {
        var status = self
        status.muted = muted
        return status
    }

    /// プロフィールへの固定の状態を変えたもの。サーバーの結果を待たずに表示へ反映するために使う。
    public func settingPinned(_ pinned: Bool) -> Status {
        var status = self
        status.pinned = pinned
        return status
    }

    /// `accountID`のアカウントがプロフィールに固定できるか。自分の投稿で、ダイレクトではないものだけ。ブーストなら元の投稿で決める。
    /// kmyblueとFedibirdはダイレクトのほかを固定でき、AkkomaとPleromaは公開の投稿（ローカルを含む）だけを固定できる。
    /// https://docs.joinmastodon.org/methods/statuses/#pin
    public func canBePinned(by accountID: String) -> Bool {
        let target = displayed
        guard target.account.id == accountID else { return false }
        return switch target.visibility {
        case .public, .unlisted, .private: true
        case .direct, .unknown: false
        case .custom(let custom):
            switch custom {
            case .publicUnlisted, .login, .mutual, .limited, .personal, .local: true
            case .circle, .external, .unleakable, .list: false
            }
        }
    }

    private enum OtherReactionCodingKeys: String, CodingKey {
        case reactions, pleroma, emojiReactions
    }

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, account, content, spoilerText, language, uri, url, mentions, tags, emojis, mediaAttachments, sensitive
        case visibility, limitedScope, localOnly, inReplyToId, inReplyToAccountId, poll, card, quote, quoteApproval, filtered, editedAt
        case circleID = "circleId"
        // Pleromaは`pleroma.list_id`で返す。ローカルでエンコードするときはここに書き出し、デコード時にも参照する。
        case pleromaListID = "pleromaListId"
        case favourited, reblogged, bookmarked, muted, pinned, favouritesCount, reblogsCount, quotesCount, emojiReactions, repliesCount
        case reblogBox = "reblog"
        case referenceIDs = "statusReferenceIds"
    }

    private enum FedibirdKeys: String, CodingKey {
        case quoteId
    }

    private enum VisibilityExtensionKeys: String, CodingKey {
        case visibilityEx
    }

    private enum PleromaKeys: String, CodingKey {
        case listId, quote, quoteId
    }

    /// Fedibirdの`circle_id`の値。Fedibirdは自分の、返信でない限定投稿にだけ項目を付け、値は投稿から3日だけ持つ。
    public enum CircleID: Hashable, Sendable, Encodable {
        /// 項目はあるが`null`。送り先の分からないサークル投稿。
        case unknown
        case id(String)

        init<Key: CodingKey>(container: KeyedDecodingContainer<Key>, key: Key) {
            self = Self.lossyString(in: container, key: key).map(Self.id) ?? .unknown
        }

        /// 文字列か数で返る識別子を文字列で読む。
        static func lossyString<Key: CodingKey>(in container: KeyedDecodingContainer<Key>, key: Key) -> String? {
            if let string = try? container.decodeIfPresent(String.self, forKey: key) { return string }
            return (try? container.decodeIfPresent(Int64.self, forKey: key)).flatMap { $0.map(String.init) }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .unknown: try container.encodeNil()
            case .id(let id): try container.encode(id)
            }
        }
    }

    /// 本文から除外する、サーバーが付与した要素。本文の文字列に影響するため、本文から生成した値のキャッシュ判定にも含める。
    public struct BodyOmissions: Hashable, Sendable {
        /// 引用元へのリンク（`quote-inline`）。引用のある投稿で除く。
        public let quoteLink: Bool
        /// 参照のページへのリンク（`reference-link-inline`）。参照が引用元の1件だけの投稿で除く。
        /// Fedibirdは引用を参照としても記録するので、カードで出す引用元を二重に示すだけになる（docs/quote.mdの「Fedibirdの形」）。
        public let referenceLink: Bool
    }

    public var bodyOmissions: BodyOmissions {
        BodyOmissions(quoteLink: quote != nil, referenceLink: quote?.quotedStatusID.map { referenceIDs == [$0] } ?? false)
    }

    /// 公開範囲。
    /// https://docs.joinmastodon.org/entities/Status/#visibility
    public enum Visibility: Hashable, Sendable, Codable {
        case `public`
        /// 公開だが、公開タイムラインには出さない。
        case unlisted
        /// フォロワーだけ。
        case `private`
        /// メンションした相手だけ。
        case direct
        /// Sciaが意味を知っている、サーバー独自の公開範囲（docs/custom-visibility.md）。
        case custom(CustomVisibility)
        /// Sciaが意味を知らない値。名前を付けずに、値のまま出す。
        /// Pleromaのリスト宛てを送る形（`list:<リストのID>`）も、予約から読み戻すとここに入る。
        case unknown(String)

        /// 届く範囲の広さの順。サーバー独自の公開範囲は、どこまで届くか分からないため最も狭いものとして扱う。
        var openness: Int {
            switch self {
            case .public: 3
            case .unlisted: 2
            case .private: 1
            case .direct, .custom, .unknown: 0
            }
        }

        /// `self`と`other`のうち、届く範囲が狭い方。
        public func narrower(_ other: Visibility) -> Visibility {
            other.openness < openness ? other : self
        }

        public init(rawValue: String) {
            self = switch rawValue {
            case "public": .public
            case "unlisted": .unlisted
            case "private": .private
            case "direct": .direct
            default: CustomVisibility(rawValue: rawValue).map(Self.custom) ?? .unknown(rawValue)
            }
        }

        public var rawValue: String {
            switch self {
            case .public: "public"
            case .unlisted: "unlisted"
            case .private: "private"
            case .direct: "direct"
            case .custom(let custom): custom.rawValue
            case .unknown(let rawValue): rawValue
            }
        }

        public init(from decoder: any Decoder) throws {
            self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    /// Sciaが意味を知っている、サーバー独自の公開範囲の値（docs/custom-visibility.mdの「対象の実装と値」）。
    /// 値を足したら、名前、届く範囲、ブースト、固定、引用できる人の`switch`がコンパイルエラーで足りない箇所を示す。
    public enum CustomVisibility: String, Hashable, Sendable, CaseIterable {
        /// kmyblueのローカル公開。
        case publicUnlisted = "public_unlisted"
        /// kmyblueのログインユーザーのみ。
        case login
        /// kmyblueとFedibirdの相互フォロー。kmyblueは`mutual`で受け付け、`limited`と`limited_scope: mutual`で返す。
        case mutual
        /// kmyblueのサークル。kmyblueは`circle`で受け付け、`limited`と`limited_scope: circle`で返す。
        case circle
        /// kmyblueの限定投稿と、Fedibirdのサークル。
        case limited
        /// Fedibirdの自分限定。
        case personal
        /// Fedibirdの外部コンテンツ。
        case external
        /// hexadonの限定公開。
        case unleakable
        /// AkkomaとPleromaのローカル。
        case local
        /// Pleromaのリスト宛て。
        case list
    }

    /// kmyblueの限定投稿の中身（`limited_scope`）。
    public enum LimitedScope: Hashable, Sendable, Codable {
        case mutual
        case circle
        /// 限定投稿への返信。返信先と同じ相手に届く。
        case reply
        case personal
        /// Sciaが意味を知らない値。
        case unknown(String)

        public init(rawValue: String) {
            self = switch rawValue {
            case "mutual": .mutual
            case "circle": .circle
            case "reply": .reply
            case "personal": .personal
            default: .unknown(rawValue)
            }
        }

        public var rawValue: String {
            switch self {
            case .mutual: "mutual"
            case .circle: "circle"
            case .reply: "reply"
            case .personal: "personal"
            case .unknown(let rawValue): rawValue
            }
        }

        public init(from decoder: any Decoder) throws {
            self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }
}

final class StatusBox: Codable, Hashable, Sendable {
    let value: Status

    init(_ value: Status) {
        self.value = value
    }

    init(from decoder: any Decoder) throws {
        value = try Status(from: decoder)
    }

    func encode(to encoder: any Encoder) throws {
        try value.encode(to: encoder)
    }

    static func == (lhs: StatusBox, rhs: StatusBox) -> Bool {
        lhs.value == rhs.value
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(value)
    }
}
