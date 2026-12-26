public import Foundation

/// アプリの外から直接開ける画面。`scia://<host>/<path>?<query>`のURLで表し、アプリのURLと、これから足すショートカットは、この型を通して画面を開く。
/// 画面を足したら、ここにも足して、外から開けるようにする（docs/app-url.mdの「開ける画面」）。
public enum AppDestination: Equatable, Sendable {
    /// `tab/<home|local|federated|notifications|search|bookmarks|favourites|scheduled|followed-tags>`。最初からあるタブを選ぶ。
    case tab(TabItem)
    /// `tab/list?id=<リストのID>`、`tab/hashtag?name=<名前>`、`tab/profile?acct=<ハンドル>`、`tab/account-hashtag?acct=<ハンドル>&name=<名前>`。足したタブを選ぶ。
    /// リストは、並びになければ自分のリストを読んで探し、選んでいるタブに開く。自分のリストにもなければ、開けなかったことと`SessionTexts.listNotFound`を出す。
    case userTab(UserTab)
    /// `settings`で設定を、`settings/<SettingsPage.rawValue>`で設定のトップ画面からその画面までプッシュして開く。
    case settings(SettingsPage?)
    /// `settings/appearance/<名前>`。「外観」の「投稿」の各項目・グループ画面（`AppearancePage`の`urlName`）か、レイアウトの画面（`LayoutEditorScreen.layoutURLName`）までプッシュして開く。
    /// `settings/appearance/layout/text/<部品>`で、レイアウト画面の上に、テキストコンテナ内の自身のテキスト項目（`LayoutEditorScreen.ownTextURLName(of:)`）をプッシュして開く。通知と引用の外観も同じ。
    case appearanceGroup(AppearanceGroup.ID)
    /// `settings/notification-appearance/<名前>`。「外観」の「通知」の各項目・グループ画面（`NotificationAppearancePage`の`urlName`）か、レイアウトの画面までプッシュして開く。
    case notificationAppearanceGroup(AppearanceGroup.ID)
    /// 「外観」の「引用」の項目画面（`AppearancePage.init(quoteURLName:)`）か、レイアウトの画面。
    case quoteAppearancePage(String)
    /// `settings/account-preset?acct=<ハンドル>`。ログインしているそのアカウントに、プリセットを割り当てる画面までプッシュして開く。`acct`のない`settings/account-preset`は、開いているアカウントの画面。
    case accountPreset(acct: String)
    /// `settings/custom-emojis?shortcode=<ショートコード>&domain=<サーバー>`。表示設定を変えたカスタム絵文字の一覧から、その絵文字の詳細までプッシュして開く。
    case customEmojiDisplay(CustomEmojiID)
    /// `profile/<user@domain>`。ローカルのアカウントは`<user>`だけでもよい。ホームのタブにプロフィールを開く。
    case profile(acct: String)
    /// `my-profile`。選んでいるタブに、自分のプロフィールを開く。
    case myProfile
    /// `profile-edit`。自分のプロフィールの編集を開く。
    case profileEdit
    case userDisplay(acct: String)
    /// `thread?id=<投稿のID>`。選んでいるタブに、その投稿のスレッドを開く。
    case thread(statusID: String)
    /// `edit-history?id=<投稿のID>`。その投稿の編集履歴を開く。
    case editHistory(statusID: String)
    /// `api-response?id=<投稿のID>`。その投稿をサーバーから再読み込みし、APIの応答のJSONを開く。
    case apiResponse(statusID: String)
    /// `quotes?id=<投稿のID>`。選んでいるタブに、その投稿を引用した投稿のタイムラインを開く。
    case quotes(statusID: String)
    /// `crash-report?id=<投稿のID>`。隔離した投稿について、開発者に送る内容の画面をモーダル表示する。
    case crashReport(statusID: String)
    /// `accounts/<followers|following>`で自分の、`?id=<アカウントのID>`でその人のフォロワーかフォローしている人のリストを開く。
    /// `accounts/endorsements?id=<アカウントのID>`で、その人がプロフィールで紹介している人のリストを開く。
    /// `accounts/<favourited|reblogged>?id=<投稿のID>`で、その投稿をお気に入りした人、ブーストした人のリストを開く。
    /// `accounts/emoji-reactioned?id=<投稿のID>&name=<絵文字>`で、その投稿にその絵文字でリアクションした人のリストを開く。
    /// `accounts/<muted|blocked>`で、自分がミュートした人、ブロックした人のリストを開く。
    case accounts(AccountList)
    /// `hashtag?name=<名前>`。選んでいるタブに、そのハッシュタグのタイムラインを開く。
    case hashtag(name: String)
    /// `account-hashtag?acct=<ハンドル>&name=<名前>`。選んでいるタブに、その人のそのハッシュタグのタイムラインを開く。
    case accountHashtag(acct: String, name: String)
    /// `search?q=<語>`。検索のタブに語を入れて確定する。`q`がなければ、検索のタブを開くだけにする。検索を無効にしていれば、選んでいるタブに検索の画面を開く。
    case search(query: String?)
    /// `search/<accounts|hashtags|statuses>?q=<語>`。選んでいるタブに、その語の検索の、その種類だけの結果を開く。
    case searchCategory(query: String, category: SearchCategory)
    /// `scheduled`。予約投稿のタイムラインを開く。タブに並べていればそのタブを、無効にしていればモーダル表示する。
    case scheduled
    /// `operation-status`。「操作の状況」の画面を開く。
    case operationStatus
    /// `notification-requests`。通知のタブに、保留中の通知のリストを開く。
    case notificationRequests
    /// `notification-request?id=<保留中の通知のID>`。通知のタブに、保留中の通知のリストと、その人からの通知をプッシュして開く。
    case notificationRequest(id: String)
    /// `notification-policy`。通知のフィルタリングの設定を開く。
    case notificationPolicy
    /// `filters`。自分のフィルターを並べた画面を開く。
    case filters
    /// `filter-editor`でフィルターを作成する画面を、`filter-editor?id=<フィルターのID>`でそのフィルターを編集する画面を開く。
    case filterEditor(id: String?)
    /// `domain-blocks`。自分がブロックしたドメインを並べた画面を開く。
    case domainBlocks
    /// `posting-defaults`。新しく投稿するときの既定の画面を開く。
    case postingDefaults
    /// `account-appearance`。アカウント設定の外観を見せる画面を開く。
    case accountAppearance
    /// `announcements`。サーバーのお知らせのリストを開く。
    case announcements
    /// アカウントの画面。サーバーにあるものの入口を並べる。決まりはdocs/account-screen.mdにある。
    case account
    /// `lists`。タブの並びにあるリストを並べた、アカウントの画面の「リスト」の画面を開く。
    case lists
    /// `in-app-browser-height`。モーダルビューを閉じてホームのタブを出し、その上にアプリ内のSafariの高さを選ぶシートを出す。
    /// `?return=<SettingsPage.rawValue>`で、シートを閉じたときにその設定の画面を開き直す。
    case inAppBrowserHeight(returningTo: SettingsPage?)
    /// `note?acct=<ハンドル>`。その人のプロフィールに書く、自分にしか見えないメモの画面を開く。
    case note(acct: String)
    /// `report?acct=<ハンドル>`。その人を通報する画面を開く。送らない限りサーバーに届かない。
    case report(acct: String)
    /// `list-membership?acct=<ハンドル>`。その人を入れるリストを選ぶ画面を開く。
    case listMembership(acct: String)
    /// `list-members?id=<リストのID>`。選んでいるタブに、そのリストのメンバーの画面を開く。
    /// 自分のリストを読んで探し、なければ画面を開かずに、開けなかったことと`SessionTexts.listNotFound`を出す。
    case listMembers(id: String)
    /// `compose/<画面>`。投稿欄で書き始め、投稿欄から開く画面を開く。
    case compose(ComposeScreen)

    /// 足したタブ。並びの項目は同じサーバーの人をサーバー名のないハンドルで持つため、比べるときにログイン中のアカウントでそろえる。
    public enum UserTab: Equatable, Sendable {
        case list(id: String)
        case hashtag(name: String)
        case profile(acct: String)
        case accountHashtag(acct: String, name: String)

        /// 通信をせずに、読めている名前だけで比べる。違うとしたときも、`needsDomain(toMatch:handles:)`がtrueなら、同じタブかもしれない。
        /// - Parameter handles: ログイン中のアカウントの、ハンドルの比べ方（`AccountSession.handles`）。
        @MainActor
        public func matches(_ item: TabItem, handles: HandleMatcher) -> Bool {
            matches(item) { handles.matchesByKnownNames($0, $1) }
        }

        /// サーバーのドメインを読めば、同じタブだと分かるかもしれないか。trueなら`AccountSession.loadUserDisplayDomain()`を待ってから比べ直す。
        @MainActor
        public func needsDomain(toMatch item: TabItem, handles: HandleMatcher) -> Bool {
            matches(item) { handles.needsDomain($0, $1) }
        }

        private func matches(_ item: TabItem, sameAcct: (String, String) -> Bool) -> Bool {
            func sameTag(_ lhs: String, _ rhs: String) -> Bool {
                Hashtag.normalizedName(lhs) == Hashtag.normalizedName(rhs)
            }
            return switch (self, item) {
            case (.list(let id), .list(let itemID, _)): id == itemID
            case (.hashtag(let name), .hashtag(let itemName, _)): sameTag(name, itemName)
            case (.profile(let acct), .profile(_, let itemAcct, _)): sameAcct(acct, itemAcct)
            case (.accountHashtag(let acct, let name), .accountHashtag(_, let itemAcct, let itemName, _)): sameTag(name, itemName) && sameAcct(acct, itemAcct)
            default: false
            }
        }
    }

    public enum AccountList: Equatable, Sendable {
        /// nilなら自分。
        case followers(accountID: String?)
        case following(accountID: String?)
        /// その人がプロフィールで紹介している人。
        case endorsements(accountID: String)
        case favourited(statusID: String)
        /// その投稿にその絵文字でリアクションした人。`name`は絵文字の名前（Unicodeの絵文字か、カスタム絵文字のショートコード）。
        case emojiReactioned(statusID: String, name: String)
        case reblogged(statusID: String)
        case muted
        case blocked

        /// 開くリスト。
        /// - Parameter myID: ログイン中のアカウントのID。誰のリストかを省いた行き先では、自分のリストを開く。
        public func kind(myID: String) -> AccountListKind {
            switch self {
            case .followers(let accountID): .followers(accountID: accountID ?? myID)
            case .following(let accountID): .following(accountID: accountID ?? myID)
            case .endorsements(let accountID): .endorsements(accountID: accountID)
            case .favourited(let statusID): .favouritedBy(statusID)
            case .emojiReactioned(let statusID, let name): .emojiReactionedBy(statusID, name: name)
            case .reblogged(let statusID): .rebloggedBy(statusID)
            case .muted: .mutes
            case .blocked: .blocks
            }
        }
    }

    /// アカウント一覧画面の遷移先。
    public init(accountList kind: AccountListKind) {
        self = switch kind {
        case .favouritedBy(let statusID): .accounts(.favourited(statusID: statusID))
        case .rebloggedBy(let statusID): .accounts(.reblogged(statusID: statusID))
        case .emojiReactionedBy(let statusID, let name): .accounts(.emojiReactioned(statusID: statusID, name: name))
        case .followers(let accountID): .accounts(.followers(accountID: accountID))
        case .following(let accountID): .accounts(.following(accountID: accountID))
        case .endorsements(let accountID): .accounts(.endorsements(accountID: accountID))
        case .listMembers(let listID): .listMembers(id: listID)
        case .mutes: .accounts(.muted)
        case .blocks: .accounts(.blocked)
        }
    }

    /// 「外観」の「投稿」および「引用」の項目・グループ画面と、投稿以外にも効く外観設定画面の遷移先。
    public init(appearancePage page: AppearancePage) {
        self = switch page {
        case .part, .group: .appearanceGroup(page.urlName)
        case .quotePart, .quoteBox: .quoteAppearancePage(page.urlName)
        case .global: .settings(.globalAppearance)
        }
    }

    public enum ComposeScreen: Equatable, Sendable {
        /// `compose/tools`。投稿欄のボタンの並び。
        case tools
        /// `compose/language`。投稿の言語。
        case language
        /// `compose/schedule`。予約の日時。予約していなければ予約を始める。
        case schedule
        /// `compose/emoji`。カスタム絵文字ピッカー。
        case emoji
        /// `compose/media-picker`。メディアを選ぶシート。
        case mediaPicker
        /// `compose/attachment?index=<n>`。n番目（0から）の添付のビューア。
        case attachment(index: Int)
        /// `compose/alt-text?index=<n>`。n番目の添付のビューアで、代替テキストを書き始める。
        case altText(index: Int)
        /// `compose/crop?index=<n>`。n番目の添付の画像を切り抜く画面。
        case crop(index: Int)
    }

    /// タブを選ぶか、タブにプッシュして見せる行き先か。上にモーダルビューがあると見えず、プッシュも機能しないので、モーダルビューを閉じてから開く。決まりはdocs/app-url.mdにある。
    /// モーダル表示する行き先は、下の画面を残したまま上に表示する。ビューアのメニューから開いた設定を閉じると、ビューアに戻るため。
    /// 予約投稿は、タブを無効にしていればモーダル表示するが、タブに並べていればタブを見せるので、こちらに入れる。
    public var showsTab: Bool {
        switch self {
        case .tab, .userTab, .profile, .myProfile, .thread, .quotes, .editHistory, .apiResponse, .hashtag, .accountHashtag, .search, .searchCategory, .scheduled,
             .notificationRequests, .notificationRequest, .listMembers:
            true
        // ミュートとブロックのリストは、アカウントの画面のサーバーでの設定の項目なので、フィルターと同じく単独のシートで出す（docs/account-screen.md）。
        case .accounts(let list):
            list != .muted && list != .blocked
        case .settings, .appearanceGroup, .notificationAppearanceGroup, .quoteAppearancePage, .accountPreset, .customEmojiDisplay, .profileEdit, .userDisplay, .operationStatus, .notificationPolicy, .filters, .filterEditor,
             .domainBlocks, .postingDefaults, .accountAppearance, .announcements, .account, .lists, .inAppBrowserHeight, .note, .report, .compose, .crashReport, .listMembership:
            false
        }
    }

    /// ログに書く説明。ハンドルやID、名前は、誰の何を開いたかが分かるので書かず、画面の種類だけにする（docs/logging.md）。
    public var logDescription: String {
        switch self {
        case .tab(let item): "tab \(item.rawValue)"
        case .userTab: "user tab"
        case .settings(let page): "settings \(page?.rawValue ?? "")"
        case .appearanceGroup(let id): "settings appearance/\(id)"
        case .notificationAppearanceGroup(let id): "settings notification-appearance/\(id)"
        case .quoteAppearancePage(let id): "settings quote-appearance/\(id)"
        case .accountPreset: "settings account-preset of account"
        case .customEmojiDisplay: "settings custom-emoji"
        case .profile: "profile"
        case .myProfile: "my profile"
        case .profileEdit: "profile edit"
        case .userDisplay: "user display"
        case .thread: "thread"
        case .quotes: "quotes"
        case .editHistory: "edit history"
        case .apiResponse: "api response"
        case .crashReport: "crash report"
        case .accounts: "accounts"
        case .hashtag: "hashtag"
        case .accountHashtag: "account hashtag"
        case .search: "search"
        case .searchCategory(_, let category): "search \(category.rawValue)"
        case .listMembership: "list membership"
        case .listMembers: "list members"
        case .scheduled: "scheduled"
        case .operationStatus: "operation status"
        case .notificationRequests: "notification requests"
        case .notificationRequest: "notification request"
        case .notificationPolicy: "notification policy"
        case .filters: "filters"
        case .filterEditor(let id): id == nil ? "filter editor new" : "filter editor"
        case .domainBlocks: "domain blocks"
        case .postingDefaults: "posting defaults"
        case .accountAppearance: "account appearance"
        case .announcements: "announcements"
        case .account: "account"
        case .lists: "lists"
        case .inAppBrowserHeight: "in-app browser height"
        case .note: "note"
        case .report: "report"
        case .compose: "compose screen"
        }
    }

    /// スキームを問わず、ホストとパスとクエリで読む。
    public init?(_ url: URL) {
        guard let host = url.host() else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func query(_ name: String) -> String? {
            items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        func index() -> Int? {
            guard let index = Int(query("index") ?? "0"), index >= 0 else { return nil }
            return index
        }
        let path = url.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parsed: AppDestination? = switch (host, path) {
        case ("tab", "list"): query("id").map { .userTab(.list(id: $0)) }
        case ("tab", "hashtag"): query("name").map { .userTab(.hashtag(name: $0)) }
        case ("tab", "profile"): query("acct").map { .userTab(.profile(acct: $0)) }
        case ("tab", "account-hashtag"): query("acct").flatMap { acct in query("name").map { .userTab(.accountHashtag(acct: acct, name: $0)) } }
        case ("tab", _): Self.fixedTabs.first { $0.rawValue == path }.map { .tab($0) }
        case ("settings", ""): .settings(nil)
        case ("settings", _) where path.hasPrefix(Self.appearanceGroupPrefix):
            Self.appearanceGroup(id: String(path.dropFirst(Self.appearanceGroupPrefix.count)))
        case ("settings", _) where path.hasPrefix(Self.notificationAppearanceGroupPrefix):
            Self.notificationAppearanceGroup(id: String(path.dropFirst(Self.notificationAppearanceGroupPrefix.count)))
        case ("settings", _) where path.hasPrefix(Self.quoteAppearancePagePrefix):
            Self.quoteAppearancePage(id: String(path.dropFirst(Self.quoteAppearancePagePrefix.count)))
        case ("settings", SettingsPage.accountPreset.rawValue) where query("acct") != nil: query("acct").map { .accountPreset(acct: $0) }
        case ("settings", SettingsPage.customEmojis.rawValue) where query("shortcode") != nil || query("domain") != nil:
            query("shortcode").flatMap { shortcode in query("domain").map { .customEmojiDisplay(CustomEmojiID(shortcode: shortcode, domain: $0)) } }
        // プリセットの編集は、どのプリセットかを画面が持つので、URLでは開かない。
        case ("settings", _): SettingsPage(rawValue: path).flatMap { $0 == .presetEditor ? nil : .settings($0) }
        case ("profile", _):
            // `@user@domain`の形で書かれていても読めるよう、先頭の@を外す。
            path.contains("/") ? nil : (path.isEmpty ? nil : .profile(acct: String(path.trimmingPrefix("@"))))
        case ("my-profile", ""): .myProfile
        case ("profile-edit", ""): .profileEdit
        case ("user-display", ""): query("acct").map { .userDisplay(acct: $0) }
        case ("thread", ""): query("id").map { .thread(statusID: $0) }
        case ("quotes", ""): query("id").map { .quotes(statusID: $0) }
        case ("edit-history", ""): query("id").map { .editHistory(statusID: $0) }
        case ("api-response", ""): query("id").map { .apiResponse(statusID: $0) }
        case ("crash-report", ""): query("id").map { .crashReport(statusID: $0) }
        case ("accounts", "followers"): .accounts(.followers(accountID: query("id")))
        case ("accounts", "following"): .accounts(.following(accountID: query("id")))
        case ("accounts", "endorsements"): query("id").map { .accounts(.endorsements(accountID: $0)) }
        case ("accounts", "favourited"): query("id").map { .accounts(.favourited(statusID: $0)) }
        case ("accounts", "emoji-reactioned"): query("id").flatMap { id in query("name").map { .accounts(.emojiReactioned(statusID: id, name: $0)) } }
        case ("accounts", "reblogged"): query("id").map { .accounts(.reblogged(statusID: $0)) }
        case ("accounts", "muted"): .accounts(.muted)
        case ("accounts", "blocked"): .accounts(.blocked)
        case ("hashtag", ""): query("name").map { .hashtag(name: $0) }
        case ("account-hashtag", ""): query("acct").flatMap { acct in query("name").map { .accountHashtag(acct: acct, name: $0) } }
        case ("search", ""): .search(query: query("q"))
        case ("search", _): SearchCategory(rawValue: path).flatMap { category in query("q").map { .searchCategory(query: $0, category: category) } }
        case ("list-membership", ""): query("acct").map { .listMembership(acct: $0) }
        case ("list-members", ""): query("id").map { .listMembers(id: $0) }
        case ("scheduled", ""): .scheduled
        case ("operation-status", ""): .operationStatus
        case ("notification-requests", ""): .notificationRequests
        case ("notification-request", ""): query("id").map { .notificationRequest(id: $0) }
        case ("notification-policy", ""): .notificationPolicy
        case ("filters", ""): .filters
        case ("filter-editor", ""): .filterEditor(id: query("id"))
        case ("domain-blocks", ""): .domainBlocks
        case ("posting-defaults", ""): .postingDefaults
        case ("account-appearance", ""): .accountAppearance
        case ("announcements", ""): .announcements
        case ("account", ""): .account
        case ("lists", ""): .lists
        case ("in-app-browser-height", ""):
            if let page = query("return") {
                SettingsPage(rawValue: page).flatMap { $0 == .presetEditor ? nil : .inAppBrowserHeight(returningTo: $0) }
            } else {
                .inAppBrowserHeight(returningTo: nil)
            }
        case ("note", ""): query("acct").map { .note(acct: $0) }
        case ("report", ""): query("acct").map { .report(acct: $0) }
        case ("compose", "tools"): .compose(.tools)
        case ("compose", "language"): .compose(.language)
        case ("compose", "schedule"): .compose(.schedule)
        case ("compose", "emoji"): .compose(.emoji)
        case ("compose", "media-picker"): .compose(.mediaPicker)
        case ("compose", "attachment"): index().map { .compose(.attachment(index: $0)) }
        case ("compose", "alt-text"): index().map { .compose(.altText(index: $0)) }
        case ("compose", "crop"): index().map { .compose(.crop(index: $0)) }
        default: nil
        }
        guard let parsed else { return nil }
        self = parsed
    }

    /// この画面を開くURL。`init?(_:)`で読み戻すと同じ画面になる。開く先を足したときに、URLの形を決め忘れないよう、すべての項目を扱う形で書く。
    /// 空の名前やID、負の番号のように、URLにしても読み戻すと別の画面になるか読めない値では、nilを返す。
    public func url(scheme: String) -> URL? {
        let (host, path, query): (String, String?, [(String, String)]) = switch self {
        case .tab(let item): ("tab", item.rawValue, [])
        case .userTab(.list(let id)): ("tab", "list", [("id", id)])
        case .userTab(.hashtag(let name)): ("tab", "hashtag", [("name", name)])
        case .userTab(.profile(let acct)): ("tab", "profile", [("acct", acct)])
        case .userTab(.accountHashtag(let acct, let name)): ("tab", "account-hashtag", [("acct", acct), ("name", name)])
        case .settings(let page): ("settings", page?.rawValue, [])
        case .appearanceGroup(let id): ("settings", Self.appearanceGroupPrefix + id, [])
        case .notificationAppearanceGroup(let id): ("settings", Self.notificationAppearanceGroupPrefix + id, [])
        case .quoteAppearancePage(let id): ("settings", Self.quoteAppearancePagePrefix + id, [])
        case .accountPreset(let acct): ("settings", SettingsPage.accountPreset.rawValue, [("acct", acct)])
        case .customEmojiDisplay(let id): ("settings", SettingsPage.customEmojis.rawValue, [("shortcode", id.shortcode), ("domain", id.domain)])
        case .profile(let acct): ("profile", acct, [])
        case .myProfile: ("my-profile", nil, [])
        case .profileEdit: ("profile-edit", nil, [])
        case .userDisplay(let acct): ("user-display", nil, [("acct", acct)])
        case .thread(let statusID): ("thread", nil, [("id", statusID)])
        case .quotes(let statusID): ("quotes", nil, [("id", statusID)])
        case .editHistory(let statusID): ("edit-history", nil, [("id", statusID)])
        case .apiResponse(let statusID): ("api-response", nil, [("id", statusID)])
        case .crashReport(let statusID): ("crash-report", nil, [("id", statusID)])
        case .accounts(.followers(let accountID)): ("accounts", "followers", accountID.map { [("id", $0)] } ?? [])
        case .accounts(.following(let accountID)): ("accounts", "following", accountID.map { [("id", $0)] } ?? [])
        case .accounts(.endorsements(let accountID)): ("accounts", "endorsements", [("id", accountID)])
        case .accounts(.favourited(let statusID)): ("accounts", "favourited", [("id", statusID)])
        case .accounts(.emojiReactioned(let statusID, let name)): ("accounts", "emoji-reactioned", [("id", statusID), ("name", name)])
        case .accounts(.reblogged(let statusID)): ("accounts", "reblogged", [("id", statusID)])
        case .accounts(.muted): ("accounts", "muted", [])
        case .accounts(.blocked): ("accounts", "blocked", [])
        case .hashtag(let name): ("hashtag", nil, [("name", name)])
        case .accountHashtag(let acct, let name): ("account-hashtag", nil, [("acct", acct), ("name", name)])
        case .search(let query): ("search", nil, query.map { [("q", $0)] } ?? [])
        case .searchCategory(let query, let category): ("search", category.rawValue, [("q", query)])
        case .listMembership(let acct): ("list-membership", nil, [("acct", acct)])
        case .listMembers(let id): ("list-members", nil, [("id", id)])
        case .scheduled: ("scheduled", nil, [])
        case .operationStatus: ("operation-status", nil, [])
        case .notificationRequests: ("notification-requests", nil, [])
        case .notificationRequest(let id): ("notification-request", nil, [("id", id)])
        case .notificationPolicy: ("notification-policy", nil, [])
        case .filters: ("filters", nil, [])
        case .filterEditor(let id): ("filter-editor", nil, id.map { [("id", $0)] } ?? [])
        case .domainBlocks: ("domain-blocks", nil, [])
        case .postingDefaults: ("posting-defaults", nil, [])
        case .accountAppearance: ("account-appearance", nil, [])
        case .announcements: ("announcements", nil, [])
        case .account: ("account", nil, [])
        case .lists: ("lists", nil, [])
        case .inAppBrowserHeight(let page): ("in-app-browser-height", nil, page.map { [("return", $0.rawValue)] } ?? [])
        case .note(let acct): ("note", nil, [("acct", acct)])
        case .report(let acct): ("report", nil, [("acct", acct)])
        case .compose(.tools): ("compose", "tools", [])
        case .compose(.language): ("compose", "language", [])
        case .compose(.schedule): ("compose", "schedule", [])
        case .compose(.emoji): ("compose", "emoji", [])
        case .compose(.mediaPicker): ("compose", "media-picker", [])
        case .compose(.attachment(let index)): ("compose", "attachment", [("index", String(index))])
        case .compose(.altText(let index)): ("compose", "alt-text", [("index", String(index))])
        case .compose(.crop(let index)): ("compose", "crop", [("index", String(index))])
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = path.map { "/\($0)" } ?? ""
        components.queryItems = query.isEmpty ? nil : query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = components.url, AppDestination(url) == self else { return nil }
        return url
    }

    /// グループ画面のパスにおける、カテゴリIDのプレフィックス。
    private static let appearanceGroupPrefix = "\(SettingsPage.appearance.rawValue)/"

    /// IDが「外観」の「投稿」のカテゴリなら、その画面。
    private static func appearanceGroup(id: String) -> AppDestination? {
        id == LayoutEditorScreen.layoutURLName || AppearancePage(urlName: id) != nil || LayoutEditorScreen.ownTextPart(urlName: id) as PostLayoutPart? != nil ? .appearanceGroup(id) : nil
    }

    private static let notificationAppearanceGroupPrefix = "\(SettingsPage.notificationAppearance.rawValue)/"
    private static let quoteAppearancePagePrefix = "\(SettingsPage.quoteAppearance.rawValue)/"

    /// IDが「外観」の「通知」のカテゴリなら、その画面。
    private static func notificationAppearanceGroup(id: String) -> AppDestination? {
        id == LayoutEditorScreen.layoutURLName || NotificationAppearancePage(urlName: id) != nil || LayoutEditorScreen.ownTextPart(urlName: id) as NotificationLayoutPart? != nil
            ? .notificationAppearanceGroup(id) : nil
    }

    /// IDが「外観」の「引用」の画面なら、その画面。
    private static func quoteAppearancePage(id: String) -> AppDestination? {
        id == LayoutEditorScreen.layoutURLName || AppearancePage(quoteURLName: id) != nil || LayoutEditorScreen.ownTextPart(urlName: id) as QuoteLayoutPart? != nil ? .quoteAppearancePage(id) : nil
    }

    /// 最初からあるタブ。足したタブは`userTab`で選ぶ。
    private static let fixedTabs: [TabItem] = [.home, .local, .federated, .notifications, .search, .bookmarks, .favourites, .scheduled, .followedTags]
}

/// 設定のトップ画面からプッシュして開く画面。`rawValue`は、`scia://settings/<rawValue>`でその画面を直接開くときの名前。
public enum SettingsPage: String, CaseIterable, Hashable, Sendable {
    /// 表示のカテゴリ。投稿と通知とメディアの外観、アニメーション、ステータスバーの通知、リンク先の読み込みを並べる。
    case display
    /// 操作のカテゴリ。対象ごとの画面（タップと長押しの操作と、その対象のメニューの並び）、リンクを開く場所、ブーストの公開範囲を並べる。
    case interaction
    /// 作成のカテゴリ。
    case compose
    /// 表示の中の、メディアの画面。HDRの明るさ、サムネイルの画質、代替テキストを並べる。
    case media
    /// 表示の中の、プロフィールの画面。アバターから取った色をプロフィールに付けるかを並べる。
    case profile
    /// 情報。アプリのビルドと、接続の状態、ライセンス、謝辞を並べる。
    case about
    case appIcon = "app-icon"
    case appearance
    /// 投稿の外にも効く外観の項目（アバターの角の丸さ、漢字の字形など）の画面。決まりはdocs/appearance.mdの「設定の画面の作り方」にある。
    case globalAppearance = "global-appearance"
    case notificationAppearance = "notification-appearance"
    /// 引用のカードとXの投稿のカードの外観。トップの画面を引用のレイアウトの編集画面にする（docs/quote-layout.md）。
    case quoteAppearance = "quote-appearance"
    /// 表示しただけで、Sciaと関係のない外のサービスへ通信する機能をまとめた画面。
    case linkLoading = "link-loading"
    /// 自動で訳す投稿の言語を選ぶ画面。決まりはdocs/auto-translation.mdにある。
    case autoTranslation = "auto-translation"
    /// 表示設定を既定から変更したカスタム絵文字を並べる画面。決まりはdocs/animated-custom-emoji.mdの「絵文字ごとの描き方」にある。
    case customEmojis = "custom-emojis"
    case userDisplays = "user-displays"
    case tabs
    /// アプリのプリセットを選ぶ画面。プリセットを作る、名前を変える、消す、選ばずに中身を変えるのもここから（docs/preset.md）。
    case presets
    /// アプリのプリセットを選ぶ画面。プリセットの画面の「アプリ」の行から開く。
    case appPreset = "app-preset"
    /// 選んでいるアカウントに、プリセットを割り当てる画面。プリセットの画面のアカウントの行から開く。
    case accountPreset = "account-preset"
    /// プリセットを選ぶ画面から、選ばずにそのプリセットの中身を変える画面。どのプリセットかは画面が持つので、URLでは開かない。
    case presetEditor = "preset-editor"
    /// プリセットを作成する・編集する画面。決まりはdocs/preset.mdの「作る・直す」にある。
    case presetManagement = "preset-management"
    /// 2つのプリセットを比べる画面。決まりはdocs/preset.mdの「プリセットを比較」にある。
    case presetComparison = "preset-comparison"
    /// アカウントの画面を、設定のトップ画面からプッシュして開く。
    case account
    /// ログインしているアカウントを並べ替え、切り替え、ログアウトする画面。決まりはdocs/account-screen.mdの「アカウントを管理」にある。
    case accountManagement = "account-management"
    case statusActions = "status-actions"
    case quotedStatusActions = "quoted-status-actions"
    case notificationActions = "notification-actions"
    case userActions = "user-actions"
    case linkActions = "link-actions"
    case externalPostActions = "external-post-actions"
    case hashtagActions = "hashtag-actions"
    case mediaActions = "media-actions"
    case reactionActions = "reaction-actions"
    case statusMenu = "status-menu"
    /// 投稿のアクションバーのボタンの並び。決まりはdocs/post-action-bar.mdにある。
    case statusActionBar = "status-action-bar"
    /// 投稿を右にスワイプ（行の先頭の側）と左にスワイプ（末尾の側）して出すボタンの並び。決まりはdocs/object-actions.mdの「投稿のスワイプ」にある。
    case statusLeadingSwipe = "status-leading-swipe"
    case statusTrailingSwipe = "status-trailing-swipe"
    case userMenu = "user-menu"
    case linkMenu = "link-menu"
    case externalPostMenu = "external-post-menu"
    case profileTextMenu = "profile-text-menu"
    case customEmojiMenu = "custom-emoji-menu"
    case hashtagMenu = "hashtag-menu"
    case mediaMenu = "media-menu"
    case reactionMenu = "reaction-menu"
    case composeTools = "compose-tools"
    case connection
    case connectionTimelines = "connection-timelines"
    case storage
    /// ストレージ設定における、表示済みメディアキャッシュの画面。
    case viewedMediaCache = "storage-viewed"
    /// ストレージ設定における、プリフェッチ済みメディアキャッシュの画面。
    case prefetchedMediaCache = "storage-prefetched"
    case licenses
    case acknowledgments

    /// 設定のトップ画面からこの画面までのナビゲーション階層。
    public var path: [SettingsPage] {
        switch self {
        case .appearance, .globalAppearance, .notificationAppearance, .quoteAppearance, .media, .profile, .customEmojis, .userDisplays, .linkLoading, .autoTranslation: [.display, self]
        case .statusActions, .quotedStatusActions, .notificationActions, .userActions, .linkActions, .externalPostActions, .hashtagActions, .mediaActions,
             .reactionActions, .profileTextMenu, .customEmojiMenu:
            [.interaction, self]
        case .statusMenu, .statusActionBar, .statusLeadingSwipe, .statusTrailingSwipe: [.interaction, .statusActions, self]
        case .userMenu: [.interaction, .userActions, self]
        case .linkMenu: [.interaction, .linkActions, self]
        case .externalPostMenu: [.interaction, .externalPostActions, self]
        case .hashtagMenu: [.interaction, .hashtagActions, self]
        case .mediaMenu: [.interaction, .mediaActions, self]
        case .reactionMenu: [.interaction, .reactionActions, self]
        case .composeTools: [.compose, self]
        case .connection, .licenses, .acknowledgments: [.about, self]
        case .connectionTimelines: [.about, .connection, self]
        case .viewedMediaCache, .prefetchedMediaCache: [.storage, self]
        case .presetManagement, .appPreset, .accountPreset: [.presets, self]
        case .presetEditor, .presetComparison: [.presets, .presetManagement, self]
        case .display, .interaction, .compose, .about, .appIcon, .tabs, .account, .accountManagement, .storage, .presets: [self]
        }
    }
}
