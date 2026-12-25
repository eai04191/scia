public import Foundation

/// 投稿に対する操作。タイムラインではメニューから選ぶ。
public enum StatusAction: Sendable {
    case reply
    case favourite
    case reblog
    /// 公開範囲を選んでブーストする。
    case reblogWithVisibility(ReblogVisibility)
    case bookmark
    /// 投稿欄で投稿を引用して書き始める。
    case quote
    /// 絵文字ピッカーを開き、選んだ絵文字で投稿にリアクションする。
    case react
    case muteConversation
    case pin
    case editHistory
    /// 投稿をお気に入りした人のリストを開く。
    case openFavouritedBy
    /// 投稿をブーストした人のリストを開く。
    case openRebloggedBy
    /// 投稿を引用した投稿のタイムラインを開く。
    case openQuotes
    /// 自分の投稿を引用できる人を変える。
    case setQuotePolicy(QuotePolicy)
    /// 自分の投稿への、この投稿による引用を取り消す。
    case revokeQuote
    case edit
    case delete
    /// 投稿欄に戻し、送るときに元の投稿を削除して再投稿する。
    case redraft
    /// 投稿をサーバーから再読み込みし、APIの応答のJSONを出す。
    case viewAPIResponse
}

/// 自動翻訳の訳文を持っている投稿で、今出している本文。
public enum TranslationDisplay: Sendable {
    case translation
    case original
}

/// フォローリクエストへの応答。
public enum FollowRequestDecision: Sendable {
    case authorize
    case reject
}

/// 投稿のメニューの項目を選択したときの操作。対象の投稿や通知は、メニューを出した場所が知っている。
public enum StatusMenuCommand {
    /// 投稿への操作。サーバーに送るものと、画面を開くもの。
    case status(StatusAction)
    case openThread
    case dismissNotification
    /// 添付ファイルをぼかす。
    case hideMedia
    case copyText(String)
    case translate(String)
    /// 自動翻訳の原文と訳文を切り替える。
    case toggleTranslation
    /// 本文の文字を選び始める。
    case selectText
    /// タイムラインで、この投稿を1番目にして投稿を選び始める。
    case select
    case url(URLMenuCommand)
    /// フォローリクエストの通知の、承認と却下。
    case followRequest(FollowRequestDecision)
    /// 保留中の通知の行の、「受け入れる」と「無視」。
    case notificationRequest(NotificationRequestDecision)
    /// ユーザーのメニューのサブメニューの項目。
    case user(MenuUser, UserMenuCommand)
    /// ハッシュタグのメニューのサブメニューの項目。
    case hashtag(Tag, HashtagMenuCommand)
    /// カスタム絵文字画像のメディアメニュー内のサブメニュー項目。
    case customEmoji(CustomEmoji, CustomEmojiMenuCommand)
    /// 「別のアカウントで」の、ほかのアカウントとしての操作。
    case otherAccount(OtherAccountCommand)
    /// ログアウトされたアカウントにログインし直す。「別のアカウントで」で、そのアカウントで投稿を探せなかったときに出す。
    case logIn(RequestAccount)
    /// このメニューの並び順の設定画面を開く。
    case customize
}

/// 「別のアカウントで」で選んだ、ほかのアカウントとしての操作。
public struct OtherAccountCommand {
    public let account: OtherAccount
    /// メニューを出した、今のアカウントでの投稿。失敗を記録するときに、今のアカウントのタイムラインの投稿を指すのに使う。
    public let original: Status
    public let action: Action

    public enum Action {
        /// そのアカウントから見た投稿への操作。投稿のIDはそのアカウントのサーバーのもの。
        case status(Status, StatusAction)
        /// 投稿に出る人への操作。
        case user(OtherAccountUserAction)
        /// 投稿のハッシュタグを、そのアカウントでフォロー、ミュート、プロフィールで紹介する。
        case hashtag(Tag, HashtagMenuCommand)
    }

    public init(account: OtherAccount, original: Status, action: Action) {
        self.account = account
        self.original = original
        self.action = action
    }

    /// 操作を行うアカウント。`ServerActions`と`ComposeStarter`に渡す。
    public var actingAccount: ActingAccount { .other(account, original: original) }
}

/// 投稿のメニュー。並びは設定の投稿のメニューに従い、関係するユーザーはユーザーのメニューのサブメニューにする。決まりはdocs/menus.mdにある。
/// 項目ごとの出す条件、名前とアイコンの切り替え、無効にする理由はここだけが知る。画面の状態に頼る条件（スレッドを開けるか、ぼかしているか、本文を選べるか）は、メニューを出す場所が渡す。
///
/// メニューを開くときは`open(groups:includesFollowRequest:)`で組む。開かずに、項目を出せるかや今の名前だけを決めるときは、何も送らない`isAvailable(_:)`と`unopenedMenu(groups:)`を使う。
@MainActor
public struct StatusMenuTree {
    /// メニューを出した要素の投稿。通知なら対象の投稿。投稿のない通知ではnil。
    public let status: Status?
    /// 通知のメニューなら、その通知。
    public let notification: MastodonNotification?
    /// メニューを見ているアカウントと、その設定で決まる値。
    public var context: StatusMenuContext
    /// カスタム絵文字画像のメディアメニュー。メディアを共有や保存できるかは配置側で決まるため、配置側が組む。nilを返した絵文字は出さない。
    public var customEmoji: @MainActor (CustomEmoji) -> MenuNode<CustomEmojiMenuCommand>?
    /// 今の時刻。締め切りの近い投票を編集できないかを決める。
    let now: Date
    /// メニューを出した行の投稿。通報に添える投稿を、この投稿から決める。引用のカードのメニューでは、カードの投稿ではなく行の投稿になる。
    public var rowStatus: Status?
    /// 行のスレッドを開けるか。スレッドの中心の投稿では開けない。
    public var canOpenThread = false
    /// 添付ファイルをぼかしているか。ぼかしている投稿では「メディアを隠す」を出さない。
    public var mediaIsCovered = false
    /// 本文の文字を選べるか。本文を表示している行でだけ選べる。
    public var canSelectText = false
    /// 自動翻訳の訳文を持っている投稿で、今どちらを出しているか。持っていなければnil。
    public var translationDisplay: TranslationDisplay?
    /// タイムラインで投稿を選び始められるか。投稿を選べるタイムラインの行でだけ選べる。
    public var canSelectPosts = false
    /// ユーザーのメニューのサブメニューに付ける、その人のアバター。nilならアバターを付けない。
    /// 「別のアカウントで」の中身では、人のIDがそのアカウントのサーバーのものなので、今のアカウントで同じ人を探して付ける。
    var userAvatar: (MenuUser) -> MenuAvatar? = { .user($0) }
    /// 「ブーストした人」に出す人。ブーストでなければnil。
    /// 「別のアカウントで」の中身では、見つけた投稿がブーストの元の投稿なので、そのサーバーで探した人を入れる。
    var booster: Account?
    /// 「通知した人」に出す人。まとめた通知では並べた人をみな出す。
    /// 「別のアカウントで」の中身では、そのサーバーで探した人を入れる。
    var notifyingAccounts: [Account]
    /// ハッシュタグの項目を組むときに、ハッシュタグの状態を再読み込みするか。メニューを開くときだけtrueにする。
    /// 開かずに組むたびに読むと、スクロールで投稿を組むたびに送ることになるため。
    private var refreshesHashtags = false

    public init(status: Status?, notification: MastodonNotification?, now: Date, context: StatusMenuContext, customEmoji: @escaping @MainActor (CustomEmoji) -> MenuNode<CustomEmojiMenuCommand>?) {
        self.status = status
        self.notification = notification
        self.now = now
        self.context = context
        self.customEmoji = customEmoji
        rowStatus = status
        booster = status?.reblog != nil ? status?.account : nil
        notifyingAccounts = notification?.sampleAccounts ?? []
    }

    /// メニューを開くときの中身。メニューを開くたびに1回呼ぶ。出す項目がなければnil。メディアのメニューの「投稿」に入れるときも、これで組む。
    ///
    /// 中身は、キャッシュしている状態でその場で組む。次に開いたときのために、メニューに出るものの次の状態を、ここで再読み込みする。
    /// - メニューに出る人との関係（1回でまとめて送る）と、出しているハッシュタグの状態
    /// - ほかのアカウントのアバターとサーバーの機能。まだ読めていないアカウントだけ
    /// - ほかのアカウントから見た、前に見つけた投稿と、そこに出る人との関係。「別のアカウントで」を出すときだけ
    /// - Parameters:
    ///   - groups: 組む並び。設定の並びは`AppSettings.statusMenuGroups(showsActionBar:)`で決める。タップや長押しに割り当てた1項目だけを組むときは、その項目だけの並びを渡す。
    ///   - includesFollowRequest: フォローリクエストの通知で、`groups`の前に、承認と却下を置くか。設定の並びで組むときだけtrueにする。
    public func open(groups: MenuLayout<StatusMenuItem>.Groups, includesFollowRequest: Bool) -> MenuNode<StatusMenuCommand>? {
        for account in context.otherAccounts {
            account.loadProfile()
            account.loadCapabilities()
        }
        var tree = self
        tree.refreshesHashtags = true
        let built = tree.menu(groups: groups, includesFollowRequest: includesFollowRequest)
        if !built.shownUserIDs.isEmpty, context.userMenu.needsRelationship {
            context.userActions?.reloadRelations(built.shownUserIDs)
        }
        built.refreshOtherAccountUsers()
        if built.showsOtherAccounts, let status {
            for account in context.otherAccounts where account.known(status) != nil {
                account.startRefreshing(status, people: built.otherAccountPeople, relationIDs: built.otherAccountRelationIDs)
            }
        }
        return built.root
    }

    /// 保留中の通知の行のメニューを開くときの中身。メニューを開くたびに1回呼ぶ。「受け入れる」と「無視」を1つのグループで置き、その下にその人のユーザーのメニューを並べる。
    /// 2つは並びの設定に載せない固定の項目。決まりはdocs/notification-filter.mdにある。その人との関係は、投稿のメニューと同じく、次に開いたときのために再読み込みする。
    /// - Parameter account: 通知を保留した相手（`NotificationRequest.account`）。
    public static func openNotificationRequest(from account: Account, context: StatusMenuContext) -> MenuNode<StatusMenuCommand> {
        let user = MenuUser.account(account)
        let tree = UserMenuTree(subject: UserMenuSubject(user), actions: context.userActions, linkBrowser: context.linkBrowser)
        let submenu = tree.submenu(groups: context.userMenu, avatar: .user(user))
        tree.reload(groups: context.userMenu)
        let answers = MenuNode<StatusMenuCommand>.group([
            .action(String(localized: "受け入れる", bundle: .module), icon: .symbol("checkmark"), .notificationRequest(.accept)),
            .action(String(localized: "無視", bundle: .module), icon: .symbol("xmark"), isDestructive: true, .notificationRequest(.dismiss)),
        ])
        return .submenu("", [answers] + (submenu.map { [$0.map { .user(user, $0) }] } ?? []))
    }

    /// メニューを開かずに組んだ中身。出す項目がなければnil。スワイプのボタンのように、項目を出せるかと、今の名前とアイコンだけを決めるのに使う。何も送らない。
    /// 画面に出すと関係やハッシュタグの状態が古いまま残るので、出すときは`open(groups:includesFollowRequest:)`で組む。
    public func unopenedMenu(groups: MenuLayout<StatusMenuItem>.Groups) -> MenuNode<StatusMenuCommand>? {
        menu(groups: groups, includesFollowRequest: false).root
    }

    /// 1項目の操作可否。アクションバーのボタンを薄く描くかを決めるのに使う。何も送らない。
    /// メニューを開くときの更新情報は組まず、項目の生成と判定はメニューと共有する。
    public func isAvailable(_ item: StatusMenuItem) -> Bool {
        var seenUserIDs: Set<String> = []
        let children = nodes(for: item) { users in
            users.filter { seenUserIDs.insert($0.id).inserted }.compactMap { userNode(for: $0) }
        }
        return MenuItemOutcome(singleItemMenu: MenuNode.group(children)).isAvailable
    }

    /// 組んだメニューと、開いたときに再読み込みするもの。出す項目がなければ`root`はnil。
    struct Built {
        let root: MenuNode<StatusMenuCommand>?
        /// ユーザーのメニューを出した人のID。メニューを開いたときに、関係をまとめて1回で再読み込みする。
        let shownUserIDs: [String]
        /// 「別のアカウントで」を組んだか。組んだときだけ、前に見つけた投稿を探し直す。
        let showsOtherAccounts: Bool
        /// 「別のアカウントで」の中で、そのアカウントから見た投稿に、関係の項目を出す人のID。投稿を探し直したあとに呼び、関係をまとめて再読み込みする。
        /// 探している間にメニューを閉じても呼び、中でメニューを組み直すので、`StatusMenuContext`のクロージャもそのときに呼ばれる。
        let otherAccountRelationIDs: @MainActor (_ found: Status, OtherAccount) -> [String]
        /// 「別のアカウントで」の中で、見つけた投稿のほかに出す人（ブーストした人、通知した人）。探し直すときに、まだ見つけていない人をそのサーバーで探す。
        let otherAccountPeople: [Account]
        /// ユーザーのメニューの「別のアカウントで」の、ほかのアカウントのアバターと、前に見つけた人との関係を再読み込みする。
        let refreshOtherAccountUsers: @MainActor () -> Void
    }

    /// 投稿のメニュー。フォローリクエストの通知では、設定の並びの前に、承認と却下を設定によらず置く。
    /// - Parameter groups: 組む並び。タップや長押しに割り当てた1項目だけを組むときは、その項目だけの並びを渡し、承認と却下は置かない。
    /// - Parameter includesFollowRequest: 承認と却下を置くか。設定の並びで組むときだけtrueにする。
    func menu(groups: MenuLayout<StatusMenuItem>.Groups, includesFollowRequest: Bool) -> Built {
        var shownUserIDs: [String] = []
        var shownUsers: [MenuUser] = []
        var seenUserIDs: Set<String> = []
        var showsOtherAccounts = false
        var children = groups.nodes { item in
            let built = nodes(for: item) { users in
                // 同じユーザーが2つの項目に該当するときは、先に出る項目で1度だけ出す。
                users.filter { seenUserIDs.insert($0.id).inserted }.compactMap { user in
                    shownUserIDs.append(user.id)
                    shownUsers.append(user)
                    return userNode(for: user)
                }
            }
            if item == .otherAccounts, !built.isEmpty { showsOtherAccounts = true }
            return built
        }
        if includesFollowRequest, let notification, notification.type == .followRequest {
            children.insert(.group([
                .action(String(localized: "承認", bundle: .module), icon: .symbol("checkmark"), .followRequest(.authorize)),
                .action(String(localized: "却下", bundle: .module), icon: .symbol("xmark"), isDestructive: true, .followRequest(.reject)),
            ]), at: 0)
        }
        return Built(
            root: children.isEmpty ? nil : .submenu("", children),
            shownUserIDs: shownUserIDs,
            showsOtherAccounts: showsOtherAccounts,
            otherAccountRelationIDs: { [self] found, account in otherAccountRelationIDs(in: found, as: account) },
            otherAccountPeople: otherAccountPeople,
            refreshOtherAccountUsers: { [self, shownUsers] in
                // 人ごとに送らず、ほかのアカウントごとにまとめて1回で読む。
                UserMenuTree.refreshOtherAccounts(of: shownUsers.map(userTree(for:)), groups: context.userMenu)
            }
        )
    }

    /// - Parameter users: ユーザーのメニューのサブメニューを組む。まだ出していない人だけを組む。
    private func nodes(for item: StatusMenuItem, users: ([MenuUser]) -> [MenuNode<StatusMenuCommand>]) -> [MenuNode<StatusMenuCommand>] {
        switch item {
        case .notifyingUser:
            return users(notifyingAccounts.map(MenuUser.account))
        case .reblogWithVisibility:
            guard let status else { return [] }
            return reblogWithVisibilityMenu(for: status, item: item).map { [$0] } ?? []
        case .quotePolicy:
            guard let status else { return [] }
            return quotePolicyMenu(for: status, item: item).map { [$0] } ?? []
        case .otherAccounts:
            guard let status else { return [] }
            return otherAccountsMenu(for: status, item: item).map { [$0] } ?? []
        case .dismissNotification:
            // 投稿のない通知（フォローなど）でも出す。
            guard notification != nil else { return [] }
            return [.action(item.title, icon: .symbol(item.symbolName), .dismissNotification)]
        case .openThread:
            guard status != nil, canOpenThread else { return [] }
            return [.action(item.title, icon: .symbol(item.symbolName), .openThread)]
        case .select:
            guard status != nil, canSelectPosts else { return [] }
            return [.action(item.title, icon: .symbol(item.symbolName), .select)]
        case .author:
            return users(status.map { [.account($0.displayed.account)] } ?? [])
        case .booster:
            return users(booster.map { [.account($0)] } ?? [])
        case .mentionedUsers:
            return users(status?.displayed.mentions.map(MenuUser.mention) ?? [])
        case .customEmojis:
            // 投稿の行に出しているリアクションのカスタム絵文字も含める。行に見えている絵文字をどれでも調べられるようにするため（docs/emoji-reaction.md）。
            let reactionEmojis = notification == nil && context.capabilities.supportsEmojiReactions ? status?.displayed.emojiReactions.compactMap { $0.emoji.resolvingImage(in: context.localReactionEmojis).customEmoji } ?? [] : []
            var seen: Set<URL> = []
            let emojis = ((notification?.emojisInRow ?? status?.emojisInRow ?? []) + reactionEmojis).filter { seen.insert($0.url).inserted }
            return emojis.compactMap { emoji in customEmoji(emoji)?.map { .customEmoji(emoji, $0) } }
        case .hashtags:
            guard let shown = status?.displayed else { return [] }
            return hashtagNodes(of: shown)
        case .customize:
            // 投稿のない通知（フォローなど）でも出す。
            return [.action(item.title, icon: .symbol(item.symbolName), .customize)]
        case .reply, .favourite, .reblog, .bookmark, .quote, .emojiReaction, .muteConversation, .pin, .toggleTranslation, .copyLink, .copyText, .share, .openInBrowser, .openInDefaultBrowser, .openInAppSafari, .editHistory, .favouritedBy, .rebloggedBy, .quotedBy, .revokeQuote, .hideMedia, .systemTranslate, .selectText, .edit, .delete, .redraft, .apiResponse:
            guard let status else { return [] }
            return statusNode(item, on: status).map { [$0] } ?? []
        }
    }

    /// 投稿への操作。ユーザーの項目は`userNode(for:)`で組むため、nilを返す。
    private func statusNode(_ item: StatusMenuItem, on status: Status) -> MenuNode<StatusMenuCommand>? {
        let shown = status.displayed
        let myAccountID = context.myAccountID
        let icon = MenuIcon.symbol(item.symbolName(favouriteIcon: context.favouriteIcon))
        if let action = item.urlAction {
            // `url`はMastodonのAPIでnullを取りうるため、ないときは無効のまま並べる。`uri`はActivityPubのIDで、ブラウザで開けるページとは限らないため代わりにしない。
            // ブーストなら元の投稿のページを指す。
            return action.node(url: shown.url, linkBrowser: context.linkBrowser).map(StatusMenuCommand.url)
        }
        switch item {
        case .reply:
            guard status.acceptsReplyAndRewrite else { return nil }
            return .action(item.title, icon: icon, .status(.reply))
        case .favourite:
            return .action(shown.favourited ? String(localized: "お気に入りを取り消す", bundle: .module) : item.title, icon: shown.favourited ? .symbol(context.favouriteIcon.fill) : icon, .status(.favourite))
        case .reblog:
            return .action(shown.reblogged ? String(localized: "ブーストを取り消す", bundle: .module) : item.title, icon: icon, isEnabled: canReblog(status), .status(.reblog))
        case .bookmark:
            return .action(shown.bookmarked ? String(localized: "ブックマークを外す", bundle: .module) : item.title, icon: shown.bookmarked ? .symbol("bookmark.slash") : icon, .status(.bookmark))
        case .quote:
            return quoteNode(item, on: status)
        case .emojiReaction:
            guard context.capabilities.supportsEmojiReactions else { return nil }
            return .action(item.title, icon: icon, .status(.react))
        case .muteConversation:
            // サーバーはどの会話でもミュートできるが、通知が届かない会話をミュートしても変わらないため、自分が加わっていそうな投稿でだけ出す。
            // 自分が途中で返信した会話で、自分へのメンションを含まない投稿には出ない。そのときは、通知か自分の投稿からミュートする。
            guard let myAccountID,
                  notification != nil || shown.account.id == myAccountID || shown.mentions.contains(where: { $0.id == myAccountID })
            else { return nil }
            return .action(shown.muted ? String(localized: "会話のミュートを解除", bundle: .module) : item.title, icon: shown.muted ? .symbol("bell") : icon, .status(.muteConversation))
        case .pin:
            guard let myAccountID, status.canBePinned(by: myAccountID) else { return nil }
            return .action(shown.pinned ? String(localized: "プロフィールの固定を外す", bundle: .module) : item.title, icon: shown.pinned ? .symbol("pin.slash") : icon, .status(.pin))
        case .copyLink, .share, .openInBrowser, .openInDefaultBrowser, .openInAppSafari:
            // 共通の項目は、上で中身から組んだ。
            return nil
        case .editHistory:
            guard shown.editedAt != nil else { return nil }
            return .action(item.title, icon: icon, .status(.editHistory))
        case .favouritedBy:
            // サーバーの数は、このサーバーが知っている分で、人のリストもこのサーバーが知っている人だけを返すため、数が0なら出さない。
            guard shown.favouritesCount > 0 else { return nil }
            return .action(item.title, subtitle: String(localized: "\(shown.favouritesCount.formatted())人", bundle: .module), icon: icon, .status(.openFavouritedBy))
        case .rebloggedBy:
            guard shown.reblogsCount > 0 else { return nil }
            return .action(item.title, subtitle: String(localized: "\(shown.reblogsCount.formatted())人", bundle: .module), icon: icon, .status(.openRebloggedBy))
        case .quotedBy:
            guard shown.quotesCount > 0 else { return nil }
            return .action(item.title, subtitle: String(localized: "\(shown.quotesCount.formatted())件", bundle: .module), icon: icon, .status(.openQuotes))
        case .revokeQuote:
            // どこに出ている投稿でも、自分の投稿を引用していて、引用が認められていれば出す。取り消すと戻せないので、赤で出す。
            guard context.capabilities.quotes.canRevoke, let myAccountID, shown.quote?.state == .accepted, shown.quote?.quotedStatus?.account.id == myAccountID else { return nil }
            return .action(item.title, icon: icon, isDestructive: true, .status(.revokeQuote))
        case .edit:
            guard let myAccountID, status.isAuthored(by: myAccountID), status.acceptsReplyAndRewrite else { return nil }
            // 投票の締め切りが近い投稿は、再送するとサーバーが拒むので、無効のまま理由を添える。
            let obstacle = status.editObstacle(now: now)
            return .action(item.title, subtitle: obstacle?.menuReason, icon: icon, isEnabled: obstacle == nil, .status(.edit))
        case .delete:
            guard let myAccountID, status.isAuthored(by: myAccountID) else { return nil }
            return .action(item.title, icon: icon, isDestructive: true, .status(.delete))
        case .redraft:
            // 送ると元の投稿が消えるので、削除と同じく赤で出す。
            guard let myAccountID, status.isAuthored(by: myAccountID), status.acceptsReplyAndRewrite else { return nil }
            return .action(item.title, icon: icon, isDestructive: true, .status(.redraft))
        case .hideMedia:
            // ぼかしている投稿では出さない。開くときは、閲覧注意と同じくぼかしをタップする。
            guard !shown.mediaAttachments.isEmpty, !mediaIsCovered else { return nil }
            let isImageOnly = shown.mediaAttachments.allSatisfy { $0.type == .image }
            return .action(isImageOnly ? String(localized: "画像を隠す", bundle: .module) : item.title, icon: icon, .hideMedia)
        case .copyText:
            guard let text = Self.plainText(of: shown) else { return nil }
            return .action(item.title, icon: icon, .copyText(text))
        case .systemTranslate:
            guard let text = Self.plainText(of: shown) else { return nil }
            return .action(item.title, icon: icon, .translate(text))
        case .toggleTranslation:
            guard let translationDisplay else { return nil }
            return .action(translationDisplay == .original ? String(localized: "訳文を表示", bundle: .module) : item.title, icon: icon, .toggleTranslation)
        case .selectText:
            guard canSelectText else { return nil }
            return .action(item.title, icon: icon, .selectText)
        case .apiResponse:
            return .action(item.title, icon: icon, .status(.viewAPIResponse))
        case .openThread, .select, .notifyingUser, .author, .booster, .mentionedUsers, .customEmojis, .hashtags, .dismissNotification, .reblogWithVisibility, .quotePolicy, .otherAccounts, .customize:
            return nil
        }
    }

    /// 投稿のメニューに置く、ユーザーのメニューのサブメニュー。
    /// Mastodonは通報する相手の投稿しか添えられないため、メニューを開いた投稿をその人が書いたときだけ添える。
    private func userNode(for user: MenuUser) -> MenuNode<StatusMenuCommand>? {
        userTree(for: user).submenu(groups: context.userMenu, avatar: userAvatar(user))?.map { .user(user, $0) }
    }

    private func userTree(for user: MenuUser) -> UserMenuTree {
        let shown = rowStatus?.displayed
        return UserMenuTree(subject: UserMenuSubject(user), actions: context.userActions, linkBrowser: context.linkBrowser, reportableStatusID: shown?.account.id == user.id ? shown?.id : nil)
    }

    /// 投稿のハッシュタグごとの、ハッシュタグのメニューのサブメニュー。中身は本文のハッシュタグを長押ししたときと同じ。
    /// サーバーと同じ決まりでそろえた名前が同じタグは、1度だけ出す。
    private func hashtagNodes(of shown: Status) -> [MenuNode<StatusMenuCommand>] {
        var seen: Set<String> = []
        let actions = refreshesHashtags ? context.hashtagActions : context.hashtagActions?.withoutRefresh
        return shown.tags.filter { seen.insert(Hashtag.normalizedName($0.name)).inserted }.compactMap { tag in
            HashtagMenuTree(name: tag.name, url: tag.url, account: shown.account, linkBrowser: context.linkBrowser, actions: actions)
                .submenu(groups: context.hashtagMenu)?
                .map { .hashtag(tag, $0) }
        }
    }

    /// 引用の項目。引用に対応していないサーバー（Mastodonの形で`quote_approval`がない）では出さない。有効にするかを決められないため。
    /// 投稿者の承認が要るときと、引用できないときは、そのことをサブタイトルに添える。決まりはdocs/quote.mdの「引用して投稿する」にある。
    private func quoteNode(_ item: StatusMenuItem, on status: Status) -> MenuNode<StatusMenuCommand>? {
        guard let availability = context.capabilities.quotes.availability(of: status, myAccountID: context.myAccountID) else { return nil }
        let subtitle: String? = switch availability {
        // ログインしていない人向けに届いた投稿は、選択してから確かめる。
        case .automatic, .unverified: nil
        case .manual: String(localized: "投稿者が承認すると表示されます", bundle: .module)
        case .denied(followersOnly: true): String(localized: "フォロワーだけが引用できます", bundle: .module)
        case .denied(followersOnly: false): String(localized: "引用できない投稿です", bundle: .module)
        }
        return .action(item.title, subtitle: subtitle, icon: .symbol(item.symbolName), isEnabled: availability.canQuote, .status(.quote))
    }

    /// 公開範囲を選んでブーストするサブメニュー。ブーストを取り消すのは「ブースト」の項目に任せ、ブーストしていない投稿でだけ出す。
    /// フォロワーのみの投稿は、選んでも元の投稿と同じ公開範囲でブーストされるため出さない。
    private func reblogWithVisibilityMenu(for status: Status, item: StatusMenuItem) -> MenuNode<StatusMenuCommand>? {
        let shown = status.displayed
        guard canReblog(status), !shown.reblogged, shown.visibility == .public || shown.visibility == .unlisted else { return nil }
        let choices: [(ReblogVisibility, Status.Visibility)] = [(.public, .public), (.unlisted, .unlisted), (.private, .private)]
        return .submenu(item.title, icon: .symbol(item.symbolName), choices.map { reblogVisibility, visibility in
            let option = VisibilityOption(visibility)
            return .action(option.title, icon: .symbol(option.symbolName), .status(.reblogWithVisibility(reblogVisibility)))
        })
    }

    /// 自分の投稿を引用できる人を変えるサブメニュー。今の値にチェックマークを付け、項目のサブタイトルにも出す。
    /// 引用に対応していないサーバーの投稿（`quote_approval`がない）と、ほかの人の投稿では出さない。
    /// フォロワーのみとメンションした相手のみの投稿は、サーバーがいつも「自分のみ」にするので、無効にして理由を添える。
    private func quotePolicyMenu(for status: Status, item: StatusMenuItem) -> MenuNode<StatusMenuCommand>? {
        guard let myAccountID = context.myAccountID, status.isAuthored(by: myAccountID), let approval = status.displayed.quoteApproval else { return nil }
        let icon = MenuIcon.symbol(item.symbolName)
        if let reason = QuotePolicy.fixedReason(for: status.displayed.visibility) {
            return .action(item.title, subtitle: reason, icon: icon, isEnabled: false, nil)
        }
        let current = approval.policy
        return .submenu(item.title, subtitle: current.title, icon: icon, QuotePolicy.allCases.map { policy in
            .action(policy.title, icon: .symbol(policy.symbolName), isSelected: policy == current, .status(.setQuotePolicy(policy)))
        })
    }

    /// 「別のアカウントで」の中に出さない項目。どのアカウントで行っても同じ結果になるもの（コピー、共有、今のアカウントで画面を開くもの、このタイムラインの表示を変えるもの）。
    static let sameForEveryAccountItems: Set<StatusMenuItem> = [
        .openThread, .select, .copyLink, .copyText, .selectText, .share, .openInBrowser, .openInDefaultBrowser, .openInAppSafari,
        .editHistory, .favouritedBy, .rebloggedBy, .quotedBy, .dismissNotification, .hideMedia, .systemTranslate, .toggleTranslation, .customEmojis, .apiResponse, .otherAccounts, .customize,
        // 引用できる人と引用の取り消しは、アカウントによって結果が違うが、「別のアカウントで」からは行えない。
        // ほかのアカウントの自分の投稿への操作で、編集や削除と違い、ほかのアカウントから行う経路をまだ作っていないため。
        .quotePolicy, .revokeQuote,
    ]
    /// 「別のアカウントで」のハッシュタグのメニューに出さない項目。どのアカウントで行っても同じ結果になるもの。
    static let sameForEveryAccountHashtagItems: Set<HashtagMenuItem> = [.timeline, .accountStatuses, .addToCompose, .openInBrowser, .openInDefaultBrowser, .openInAppSafari, .copyLink, .share, .customize]
    /// 「別のアカウントで」のユーザーのメニューに出さない項目。どのアカウントで行っても同じ結果になるもの。
    static let sameForEveryAccountUserItems: Set<UserMenuItem> = [.profile, .copyHandle, .copyUsername, .copyServer, .copyLink, .share, .openInBrowser, .openInDefaultBrowser, .openInAppSafari, .autoTranslation, .editDisplay, .customize]

    /// 「別のアカウントで」のサブメニュー。
    private func otherAccountsMenu(for status: Status, item: StatusMenuItem) -> MenuNode<StatusMenuCommand>? {
        OtherAccount.accountsMenu(context.otherAccounts, title: item.title, symbolName: item.symbolName) { account in
            otherAccountNodes(for: status, as: account)
        }
    }

    /// `account`から見た投稿のメニュー。キャッシュしている投稿があればすぐ組み、なければ開いてから探す。
    private func otherAccountNodes(for status: Status, as account: OtherAccount) -> [MenuNode<StatusMenuCommand>] {
        // まだ探していない人がいれば、その人を出せるよう、開いてから探す。
        if let known = account.known(status), !otherAccountPeople.contains(where: account.needsResolving) {
            return otherAccountItems(for: known, original: status, as: account)
        }
        return [.deferred { [self] in
            // 投稿と、投稿のほかに出る人を、そのサーバーで同時に探す。
            async let lookedUp = account.lookup(status)
            await account.resolve(otherAccountPeople)
            switch await lookedUp {
            case .found(let found):
                // 出る人の関係を、人ごとに送らずまとめて1回で読む。関係の項目は、この読み込みを待って中身を渡す。
                account.reloadRelations(otherAccountRelationIDs(in: found, as: account))
                return otherAccountItems(for: found, original: status, as: account)
            case .notFound:
                return [.action(String(localized: "このアカウントからは見られない投稿です", bundle: .module), nil)]
            case .failed(let error):
                return OtherAccount.lookupFailureNodes(title: String(localized: "投稿を探せませんでした", bundle: .module), error: error, logIn: StatusMenuCommand.logIn)
            }
        }]
    }

    /// `account`から見た投稿`found`への操作。投稿のメニューと同じ組み方で、そのアカウントとして組む。
    /// - Parameter original: メニューを出した、今のアカウントでの投稿。
    private func otherAccountItems(for found: Status, original status: Status, as account: OtherAccount) -> [MenuNode<StatusMenuCommand>] {
        let root = otherAccountTree(for: found, original: status, as: account).menu(groups: otherAccountStatusGroups, includesFollowRequest: false).root
        return root?.children.map { node in
            node.map { command in
                // 組む並びから、ここで包まない命令を出す項目を除いているので、ほかの命令は来ない。
                switch command {
                case .status(let action):
                    .otherAccount(OtherAccountCommand(account: account, original: status, action: .status(found, action)))
                case .user(let user, let userCommand):
                    OtherAccountUserAction(userCommand, id: user.id, acct: user.acct).map {
                        .otherAccount(OtherAccountCommand(account: account, original: status, action: .user($0)))
                    } ?? command
                case .hashtag(let tag, let hashtagCommand):
                    .otherAccount(OtherAccountCommand(account: account, original: status, action: .hashtag(tag, hashtagCommand)))
                default:
                    command
                }
            }
        } ?? []
    }

    /// `account`から見た投稿`found`で、ユーザーのメニューの関係の項目を出す人のID。並びで人や関係の項目を出していなければ空。
    func otherAccountRelationIDs(in found: Status, as account: OtherAccount) -> [String] {
        guard let status else { return [] }
        let tree = otherAccountTree(for: found, original: status, as: account)
        guard tree.context.userMenu.needsRelationship else { return [] }
        // 人を集めるだけなので、ハッシュタグは組まない。組むと、ハッシュタグのリストの再読み込みを、メニューを組んだときと重ねて送るため。
        return tree.menu(groups: otherAccountStatusGroups.excluding([.hashtags]), includesFollowRequest: false).shownUserIDs
    }

    /// 「別のアカウントで」の中の投稿のメニューの並び。投稿のメニューの並びから、出さない項目を除く。
    private var otherAccountStatusGroups: MenuLayout<StatusMenuItem>.Groups {
        context.otherAccountGroups.excluding(Self.sameForEveryAccountItems)
    }

    /// 見つけた投稿のほかに「別のアカウントで」の中に出す人。そのサーバーでのIDが分からないため、プロフィールのURLで探す。
    /// 並びで出さない人は探さない。探す通信を省き、初めて開いたメニューで待たせないため。
    private var otherAccountPeople: [Account] {
        let groups = otherAccountStatusGroups
        let items = Set((groups.main + groups.more).flatMap(\.items))
        let userGroups = otherAccountUserGroups
        guard !(userGroups.main + userGroups.more).isEmpty else { return [] }
        let boosters = items.contains(.booster) ? (booster.map { [$0] } ?? []) : []
        return boosters + (items.contains(.notifyingUser) ? notifyingAccounts : [])
    }

    /// 「別のアカウントで」の中のユーザーのメニューの並び。ユーザーのメニューの並びから、出さない項目を除く。
    private var otherAccountUserGroups: MenuLayout<UserMenuItem>.Groups {
        context.userMenu.excluding(UserMenuTree.otherAccountExcludedItems)
    }

    /// `account`から見た投稿`found`のメニューを、そのアカウントとして組むもの。
    /// - Parameter status: メニューを出した、今のアカウントでの投稿。人のアバターを探すのに使う。
    private func otherAccountTree(for found: Status, original status: Status, as account: OtherAccount) -> StatusMenuTree {
        var context = context
        context.myAccountID = account.credential.accountID
        context.capabilities = account.capabilities
        context.localReactionEmojis = [:]
        context.userActions = account.userActions
        context.userMenu = otherAccountUserGroups
        context.hashtagActions = account.hashtagActions
        context.hashtagMenu = context.hashtagMenu.excluding(Self.sameForEveryAccountHashtagItems)
        context.otherAccounts = []
        // 「カスタム絵文字」は、どのアカウントで行っても同じ結果になるので、並びから除いてある。
        var tree = StatusMenuTree(status: found, notification: nil, now: now, context: context) { _ in nil }
        tree.refreshesHashtags = refreshesHashtags
        tree.booster = booster.flatMap(account.person)
        tree.notifyingAccounts = notifyingAccounts.compactMap(account.person)
        // IDはそのアカウントのサーバーのものなので、今のアカウントで同じ人をプロフィールのURLで探してアバターを付ける。
        // IDで探すと、今のアカウントのサーバーで同じIDの別の人のアバターを出しうる。見つからないメンションにはアバターを付けない。
        let originalUsers = [MenuUser.account(status.displayed.account)] + status.displayed.mentions.map(MenuUser.mention) + otherAccountPeople.map(MenuUser.account)
        tree.userAvatar = { user in
            if let url = user.url, let same = originalUsers.first(where: { $0.url == url }) { return .user(same) }
            if case .account = user { return .user(user) }
            return nil
        }
        return tree
    }

    private func canReblog(_ status: Status) -> Bool {
        guard let myAccountID = context.myAccountID else { return false }
        return status.canBeReblogged(by: myAccountID)
    }

    /// コピーや翻訳に渡す本文。書式やリンクは落とし、文字だけにする。カスタム絵文字は`:shortcode:`のまま残し、サーバーが短縮して表示するURLは元の文字に戻す。
    /// 本文が空白だけならnil。
    public static func plainText(of status: Status) -> String? {
        let text = RichText.status(status).copiedText
        return text.allSatisfy(\.isWhitespace) ? nil : text
    }
}
