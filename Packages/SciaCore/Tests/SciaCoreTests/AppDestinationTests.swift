import Foundation
import Testing
@testable import SciaCore

struct AppDestinationTests {
    @Test func readsScreens() throws {
        let expected: [(String, AppDestination?)] = [
            ("scia://tab/home", .tab(.home)),
            ("scia://tab/scheduled", .tab(.scheduled)),
            ("scia://tab/list?id=12", .userTab(.list(id: "12"))),
            ("scia://tab/hashtag?name=scia", .userTab(.hashtag(name: "scia"))),
            ("scia://tab/profile?acct=bob%40example.com", .userTab(.profile(acct: "bob@example.com"))),
            ("scia://tab/account-hashtag?acct=bob&name=scia", .userTab(.accountHashtag(acct: "bob", name: "scia"))),
            ("scia://tab/account-hashtag?acct=bob", nil),
            ("scia://tab/unknown", nil),
            ("scia://settings", .settings(nil)),
            ("scia://settings/unknown", nil),
            // プリセットの編集は、どのプリセットかを画面が持つので、高さのシートの戻り先にもしない。
            ("scia://in-app-browser-height?return=preset-editor", nil),
            ("scia://profile/@bob@example.com", .profile(acct: "bob@example.com")),
            ("scia://profile", nil),
            ("scia://my-profile", .myProfile),
            ("scia://profile-edit", .profileEdit),
            ("scia://user-display?acct=bob@example.com", .userDisplay(acct: "bob@example.com")),
            ("scia://thread?id=123", .thread(statusID: "123")),
            ("scia://thread", nil),
            ("scia://thread?id=", nil),
            ("scia://edit-history?id=123", .editHistory(statusID: "123")),
            ("scia://api-response?id=123", .apiResponse(statusID: "123")),
            ("scia://api-response", nil),
            ("scia://crash-report?id=123", .crashReport(statusID: "123")),
            ("scia://crash-report", nil),
            ("scia://accounts/followers", .accounts(.followers(accountID: nil))),
            ("scia://accounts/following?id=9", .accounts(.following(accountID: "9"))),
            ("scia://accounts/favourited?id=123", .accounts(.favourited(statusID: "123"))),
            ("scia://accounts/reblogged?id=123", .accounts(.reblogged(statusID: "123"))),
            ("scia://accounts/favourited", nil),
            ("scia://hashtag?name=scia", .hashtag(name: "scia")),
            ("scia://account-hashtag?acct=bob&name=scia", .accountHashtag(acct: "bob", name: "scia")),
            ("scia://search", .search(query: nil)),
            ("scia://search?q=%E7%8C%AB%20%26%20%E7%8A%AC", .search(query: "猫 & 犬")),
            ("scia://search?q=", .search(query: nil)),
            ("scia://tab/search", .tab(.search)),
            ("scia://scheduled", .scheduled),
            ("scia://operation-status", .operationStatus),
            ("scia://notification-requests", .notificationRequests),
            ("scia://notification-request?id=7", .notificationRequest(id: "7")),
            ("scia://notification-request", nil),
            ("scia://notification-policy", .notificationPolicy),
            ("scia://filters", .filters),
            ("scia://filter-editor", .filterEditor(id: nil)),
            ("scia://filter-editor?id=5", .filterEditor(id: "5")),
            ("scia://lists", .lists),
            ("scia://settings/account-preset", .settings(.accountPreset)),
            ("scia://settings/account-preset?acct=bob%40example.com", .accountPreset(acct: "bob@example.com")),
            ("scia://settings/custom-emojis", .settings(.customEmojis)),
            ("scia://settings/custom-emojis?shortcode=blob_cat&domain=Example.com", .customEmojiDisplay(CustomEmojiID(shortcode: "blob_cat", domain: "example.com"))),
            ("scia://settings/custom-emojis?shortcode=blob_cat", nil),
            ("scia://posting-defaults", .postingDefaults),
            ("scia://account-appearance", .accountAppearance),
            ("scia://quotes?id=123", .quotes(statusID: "123")),
            ("scia://quotes", nil),
            ("scia://announcements", .announcements),
            ("scia://in-app-browser-height", .inAppBrowserHeight(returningTo: nil)),
            ("scia://in-app-browser-height?return=interaction", .inAppBrowserHeight(returningTo: .interaction)),
            ("scia://in-app-browser-height?return=unknown", nil),
            ("scia://note?acct=bob%40example.com", .note(acct: "bob@example.com")),
            ("scia://report?acct=bob", .report(acct: "bob")),
            ("scia://compose/tools", .compose(.tools)),
            ("scia://compose/language", .compose(.language)),
            ("scia://compose/schedule", .compose(.schedule)),
            ("scia://compose/emoji", .compose(.emoji)),
            ("scia://compose/media-picker", .compose(.mediaPicker)),
            ("scia://compose/attachment", .compose(.attachment(index: 0))),
            ("scia://compose/alt-text?index=2", .compose(.altText(index: 2))),
            ("scia://compose/crop?index=1", .compose(.crop(index: 1))),
            ("scia://compose/crop?index=-1", nil),
            ("scia://unknown", nil),
        ]
        for (string, destination) in expected {
            #expect(AppDestination(try #require(URL(string: string))) == destination, "\(string)")
        }
    }

    /// どの設定の画面も、URLで開ける。プリセットの編集は、どのプリセットかを画面が持つので開かない。
    @Test(arguments: SettingsPage.allCases)
    func readsEverySettingsPage(_ page: SettingsPage) throws {
        let url = try #require(URL(string: "scia://settings/\(page.rawValue)"))
        #expect(AppDestination(url) == (page == .presetEditor ? nil : .settings(page)))
    }

    /// 「外観」の「投稿」のどの部品の画面も、部品に結び付かないグループの画面も、URLで開ける。ほかの名前は読まない。
    @Test(arguments: AppearancePage.all.map(\.urlName))
    func readsEveryAppearanceGroup(_ id: AppearanceGroup.ID) throws {
        let url = try #require(URL(string: "scia://settings/appearance/\(id)"))
        #expect(AppDestination(url) == .appearanceGroup(id))
    }

    @Test func ignoresUnknownAppearanceGroup() throws {
        #expect(AppDestination(try #require(URL(string: "scia://settings/appearance/unknown"))) == nil)
        // 部品の画面に替えた分類の名前は読まない。
        #expect(AppDestination(try #require(URL(string: "scia://settings/appearance/xPost"))) == nil)
    }

    /// 「外観」の「通知」のどの部品とグループの画面も、URLで開ける。「外観」の「投稿」の分類の名前は読まない。
    @Test(arguments: NotificationAppearancePage.all.map(\.urlName))
    func readsEveryNotificationAppearancePage(_ id: String) throws {
        let url = try #require(URL(string: "scia://settings/notification-appearance/\(id)"))
        #expect(AppDestination(url) == .notificationAppearanceGroup(id))
    }

    /// 部品の画面に替えた分類の名前は読まない。
    @Test(arguments: ["group", "account", "quoted"])
    func ignoresReplacedNotificationAppearanceGroup(_ id: String) throws {
        #expect(AppDestination(try #require(URL(string: "scia://settings/notification-appearance/\(id)"))) == nil)
    }

    /// 3つの外観の設定のレイアウトの画面を、どれもURLで開ける。
    @Test func readsLayoutScreens() throws {
        let name = LayoutEditorScreen.layoutURLName
        #expect(AppDestination(try #require(URL(string: "scia://settings/appearance/\(name)"))) == .appearanceGroup(name))
        #expect(AppDestination(try #require(URL(string: "scia://settings/notification-appearance/\(name)"))) == .notificationAppearanceGroup(name))
        #expect(AppDestination(try #require(URL(string: "scia://settings/quote-appearance/\(name)"))) == .quoteAppearancePage(name))
    }

    /// 文字のコンテナの自分の文字の項目は、どのレイアウトでも、文字のコンテナにする部品ごとにURLで開け、読み戻すと同じ画面になる。
    @Test func readsOwnTextItems() throws {
        let destinations = PostLayoutPart.textParts.map { AppDestination.appearanceGroup(LayoutEditorScreen.ownTextURLName(of: $0)) }
            + NotificationLayoutPart.textParts.map { AppDestination.notificationAppearanceGroup(LayoutEditorScreen.ownTextURLName(of: $0)) }
            + QuoteLayoutPart.textParts.map { AppDestination.quoteAppearancePage(LayoutEditorScreen.ownTextURLName(of: $0)) }
        for destination in destinations {
            let url = try #require(destination.url(scheme: "scia"))
            #expect(AppDestination(url) == destination, "\(url.absoluteString)")
        }
        #expect(AppDestination(try #require(URL(string: "scia://settings/appearance/layout/text/body"))) == .appearanceGroup("layout/text/body"))
        #expect(AppDestination(try #require(URL(string: "scia://settings/notification-appearance/layout/text/header"))) == .notificationAppearanceGroup("layout/text/header"))
        #expect(AppDestination(try #require(URL(string: "scia://settings/quote-appearance/layout/text/name"))) == .quoteAppearancePage("layout/text/name"))
    }

    /// 文字のコンテナにしない部品と、ほかのレイアウトの部品は、自分の文字の項目として読まない。
    @Test(arguments: ["scia://settings/appearance/layout/text/avatar", "scia://settings/appearance/layout/text/header", "scia://settings/notification-appearance/layout/text/time", "scia://settings/appearance/layout/text/"])
    func ignoresOwnTextOfOtherParts(_ string: String) throws {
        #expect(AppDestination(try #require(URL(string: string))) == nil)
    }

    @Test func ignoresPostGroupAsNotificationAppearanceGroup() throws {
        #expect(AppDestination(try #require(URL(string: "scia://settings/notification-appearance/name"))) == nil)
    }

    /// 開く先の項目ごとに1つ以上。開く先を足したら、ここにも足す。
    static let samples: [AppDestination] = [.tab(.home), .tab(.scheduled)]
        + [.userTab(.list(id: "12")), .userTab(.hashtag(name: "日本語")), .userTab(.profile(acct: "bob@example.com")), .userTab(.accountHashtag(acct: "bob", name: "scia"))]
        + [.settings(nil)] + SettingsPage.allCases.filter { $0 != .presetEditor }.map { .settings($0) } + [.appearanceGroup("name"), .notificationAppearanceGroup("header"), .quoteAppearancePage("name")]
        + [.accountPreset(acct: "bob@example.com"), .customEmojiDisplay(CustomEmojiID(shortcode: "blob_cat", domain: "example.com"))]
        + [.profile(acct: "bob@example.com"), .profile(acct: "bob"), .myProfile, .profileEdit, .userDisplay(acct: "bob@example.com")]
        + [.thread(statusID: "123"), .editHistory(statusID: "123"), .apiResponse(statusID: "123"), .crashReport(statusID: "123")]
        + [.accounts(.followers(accountID: nil)), .accounts(.followers(accountID: "9")), .accounts(.following(accountID: nil)), .accounts(.following(accountID: "9"))]
        + [.accounts(.favourited(statusID: "123")), .accounts(.reblogged(statusID: "123")), .accounts(.emojiReactioned(statusID: "123", name: "👍")), .accounts(.emojiReactioned(statusID: "123", name: "blob_cat")), .accounts(.muted), .accounts(.blocked)]
        + [.hashtag(name: "日本語 & tag"), .accountHashtag(acct: "bob@example.com", name: "scia"), .search(query: nil), .search(query: "https://example.com/@bob/1"), .scheduled, .operationStatus]
        + [.notificationRequests, .notificationRequest(id: "7"), .notificationPolicy, .filters, .filterEditor(id: nil), .filterEditor(id: "5"), .domainBlocks, .postingDefaults, .accountAppearance, .quotes(statusID: "123"), .announcements, .account, .lists, .inAppBrowserHeight(returningTo: nil), .inAppBrowserHeight(returningTo: .interaction)]
        + [.note(acct: "bob@example.com"), .report(acct: "bob+1@example.com"), .listMembership(acct: "bob@example.com"), .listMembers(id: "12"), .accounts(.endorsements(accountID: "9"))]
        + SearchCategory.allCases.map { .searchCategory(query: "日本語 & tag", category: $0) }
        + [.compose(.tools), .compose(.language), .compose(.schedule), .compose(.emoji), .compose(.mediaPicker)]
        + [.compose(.attachment(index: 0)), .compose(.altText(index: 2)), .compose(.crop(index: 3))]

    /// 作ったURLを読み戻すと、同じ開く先になる。URLの形を書いても、読み取りを書き忘れていればURLを作れずに落ちる。
    @Test(arguments: samples)
    func readsBackItsOwnURL(_ destination: AppDestination) throws {
        let url = try #require(destination.url(scheme: "scia"))
        #expect(url.scheme == "scia")
        #expect(AppDestination(url) == destination, "\(url.absoluteString)")
    }

    /// ミュートとブロックの人のリストは、アカウントの画面のサーバーでの設定の項目なので、ほかの人のリストと違いタブにプッシュせずにシートで出す。
    @Test func moderationListsAreSheets() {
        #expect(!AppDestination.accounts(.muted).showsTab)
        #expect(!AppDestination.accounts(.blocked).showsTab)
        #expect(AppDestination.accounts(.followers(accountID: nil)).showsTab)
    }

    /// 見本が、開く先のすべての項目を含む。開く先を足すと`kind(of:)`がビルドできなくなり、足した種類の見本がなければこのテストが落ちる。
    @Test func samplesCoverEveryKind() {
        #expect(Set(Self.samples.map(Self.kind(of:))) == Set(Kind.allCases))
    }

    @Test(arguments: [
        AppDestination.hashtag(name: ""),
        .thread(statusID: ""),
        .search(query: ""),
        .profile(acct: ""),
        .accounts(.followers(accountID: "")),
        .compose(.crop(index: -1)),
        .userTab(.accountHashtag(acct: "bob", name: "")),
        .filterEditor(id: ""),
        .accountPreset(acct: ""),
        .customEmojiDisplay(CustomEmojiID(shortcode: "", domain: "example.com")),
    ])
    func refusesValuesThatDoNotReadBack(_ destination: AppDestination) {
        #expect(destination.url(scheme: "scia") == nil)
    }

    enum Kind: CaseIterable {
        case tab, userTabList, userTabHashtag, userTabProfile, userTabAccountHashtag, settings, appearanceGroup, notificationAppearanceGroup, quoteAppearancePage, accountPreset, customEmojiDisplay, profile, myProfile, profileEdit, userDisplay
        case thread, editHistory, apiResponse, crashReport, followers, following, favourited, reblogged, emojiReactioned, muted, blocked, hashtag, accountHashtag, search, scheduled, operationStatus
        case notificationRequests, notificationRequest, notificationPolicy, filters, filterEditor, domainBlocks, postingDefaults, accountAppearance, quotes, announcements, account, lists, inAppBrowserHeight
        case note, report, endorsements, listMembership, listMembers, searchCategory, composeTools, composeLanguage, composeSchedule, composeEmoji, composeMediaPicker, composeAttachment, composeAltText, composeCrop
    }

    static func kind(of destination: AppDestination) -> Kind {
        switch destination {
        case .tab: .tab
        case .userTab(.list): .userTabList
        case .userTab(.hashtag): .userTabHashtag
        case .userTab(.profile): .userTabProfile
        case .userTab(.accountHashtag): .userTabAccountHashtag
        case .settings: .settings
        case .appearanceGroup: .appearanceGroup
        case .notificationAppearanceGroup: .notificationAppearanceGroup
        case .quoteAppearancePage: .quoteAppearancePage
        case .accountPreset: .accountPreset
        case .customEmojiDisplay: .customEmojiDisplay
        case .profile: .profile
        case .myProfile: .myProfile
        case .profileEdit: .profileEdit
        case .userDisplay: .userDisplay
        case .thread: .thread
        case .editHistory: .editHistory
        case .apiResponse: .apiResponse
        case .crashReport: .crashReport
        case .accounts(.followers): .followers
        case .accounts(.following): .following
        case .accounts(.favourited): .favourited
        case .accounts(.reblogged): .reblogged
        case .accounts(.emojiReactioned): .emojiReactioned
        case .accounts(.endorsements): .endorsements
        case .listMembership: .listMembership
        case .listMembers: .listMembers
        case .searchCategory: .searchCategory
        case .accounts(.muted): .muted
        case .accounts(.blocked): .blocked
        case .hashtag: .hashtag
        case .accountHashtag: .accountHashtag
        case .search: .search
        case .scheduled: .scheduled
        case .operationStatus: .operationStatus
        case .notificationRequests: .notificationRequests
        case .notificationRequest: .notificationRequest
        case .notificationPolicy: .notificationPolicy
        case .filters: .filters
        case .filterEditor: .filterEditor
        case .domainBlocks: .domainBlocks
        case .postingDefaults: .postingDefaults
        case .accountAppearance: .accountAppearance
        case .quotes: .quotes
        case .announcements: .announcements
        case .account: .account
        case .lists: .lists
        case .inAppBrowserHeight: .inAppBrowserHeight
        case .note: .note
        case .report: .report
        case .compose(.tools): .composeTools
        case .compose(.language): .composeLanguage
        case .compose(.schedule): .composeSchedule
        case .compose(.emoji): .composeEmoji
        case .compose(.mediaPicker): .composeMediaPicker
        case .compose(.attachment): .composeAttachment
        case .compose(.altText): .composeAltText
        case .compose(.crop): .composeCrop
        }
    }

    /// 「外観」の「投稿」と「外観」の「引用」の画面と、投稿の外にも効く外観の項目の画面は、どれもURLで開け、読み戻すと同じ画面になる。
    /// 項目の行から所有元の画面へ進むとき（`AppearanceFollowSection`）に、遷移先がURLで開けない値にならないようにする。
    @Test(arguments: AppearancePage.owners)
    func opensEveryAppearancePage(_ page: AppearancePage) throws {
        let destination = AppDestination(appearancePage: page)
        let url = try #require(destination.url(scheme: "scia"))
        #expect(AppDestination(url) == destination)
    }

    @Test func pushesStorageBeforeMediaCache() {
        #expect(SettingsPage.viewedMediaCache.path == [.storage, .viewedMediaCache])
        #expect(SettingsPage.licenses.path == [.about, .licenses])
        #expect(SettingsPage.acknowledgments.path == [.about, .acknowledgments])
    }

    /// 分類の中の画面は、分類の画面を挟んで開く。対象のメニューは、その対象の画面も挟む。戻ると、挟んだ画面に1つずつ戻る。
    @Test func pushesCategoryBeforeItsPages() {
        #expect(SettingsPage.appearance.path == [.display, .appearance])
        #expect(SettingsPage.linkLoading.path == [.display, .linkLoading])
        #expect(SettingsPage.media.path == [.display, .media])
        #expect(SettingsPage.profile.path == [.display, .profile])
        #expect(SettingsPage.autoTranslation.path == [.display, .autoTranslation])
        #expect(SettingsPage.statusMenu.path == [.interaction, .statusActions, .statusMenu])
        #expect(SettingsPage.mediaMenu.path == [.interaction, .mediaActions, .mediaMenu])
        #expect(SettingsPage.profileTextMenu.path == [.interaction, .profileTextMenu])
        #expect(SettingsPage.mediaActions.path == [.interaction, .mediaActions])
        #expect(SettingsPage.quotedStatusActions.path == [.interaction, .quotedStatusActions])
        #expect(SettingsPage.composeTools.path == [.compose, .composeTools])
        #expect(SettingsPage.tabs.path == [.tabs])
        #expect(SettingsPage.appIcon.path == [.appIcon])
        #expect(SettingsPage.account.path == [.account])
        #expect(SettingsPage.connection.path == [.about, .connection])
        #expect(SettingsPage.connectionTimelines.path == [.about, .connection, .connectionTimelines])
    }

    /// ログには、誰の何を開いたかが分かるハンドルやIDを書かない。
    @Test func logsWithoutIdentifiers() {
        #expect(!AppDestination.note(acct: "bob@example.com").logDescription.contains("bob"))
        #expect(!AppDestination.thread(statusID: "123").logDescription.contains("123"))
    }

    /// タブを表示する遷移先は、上のモーダルビューを閉じてから開く。モーダルビューを出したままでは見えず、プッシュもできないため。
    /// モーダルとして重ねる遷移先は、下の画面を残して開く。ビューアのメニューから開いた設定を閉じると、ビューアに戻るため。
    @Test func tellsWhichDestinationsShowTabs() {
        #expect(AppDestination.tab(.home).showsTab)
        #expect(AppDestination.userTab(.list(id: "1")).showsTab)
        #expect(AppDestination.profile(acct: "bob").showsTab)
        #expect(AppDestination.myProfile.showsTab)
        #expect(AppDestination.thread(statusID: "1").showsTab)
        #expect(AppDestination.editHistory(statusID: "1").showsTab)
        #expect(AppDestination.apiResponse(statusID: "1").showsTab)
        #expect(!AppDestination.crashReport(statusID: "1").showsTab)
        #expect(AppDestination.accounts(.followers(accountID: nil)).showsTab)
        #expect(AppDestination.hashtag(name: "a").showsTab)
        #expect(AppDestination.accountHashtag(acct: "bob", name: "a").showsTab)
        #expect(AppDestination.search(query: nil).showsTab)
        #expect(AppDestination.scheduled.showsTab)
        #expect(AppDestination.notificationRequests.showsTab)
        #expect(AppDestination.notificationRequest(id: "1").showsTab)

        #expect(!AppDestination.settings(nil).showsTab)
        #expect(!AppDestination.appearanceGroup("row").showsTab)
        #expect(!AppDestination.notificationAppearanceGroup("header").showsTab)
        #expect(!AppDestination.profileEdit.showsTab)
        #expect(!AppDestination.operationStatus.showsTab)
        #expect(!AppDestination.notificationPolicy.showsTab)
        #expect(!AppDestination.announcements.showsTab)
        #expect(!AppDestination.inAppBrowserHeight(returningTo: nil).showsTab)
        #expect(!AppDestination.note(acct: "bob").showsTab)
        #expect(!AppDestination.report(acct: "bob").showsTab)
        #expect(!AppDestination.compose(.tools).showsTab)
    }

    @MainActor
    @Test func matchesUserTabsLikeTheLayout() {
        let handles = HandleMatcher(server: "example.social", knownDomain: { "example.social" }, loadDomain: { throw URLError(.notConnectedToInternet) })
        #expect(AppDestination.UserTab.profile(acct: "bob@example.social").matches(.profile(accountID: "2", acct: "bob"), handles: handles))
        #expect(AppDestination.UserTab.profile(acct: "@Bob").matches(.profile(accountID: "2", acct: "bob"), handles: handles))
        #expect(!AppDestination.UserTab.profile(acct: "bob@other.example").matches(.profile(accountID: "2", acct: "bob"), handles: handles))
        #expect(AppDestination.UserTab.hashtag(name: "ＳＣＩＡ").matches(.hashtag(name: "scia"), handles: handles))
        #expect(AppDestination.UserTab.accountHashtag(acct: "bob@example.social", name: "Café").matches(.accountHashtag(accountID: "2", acct: "bob", name: "cafe"), handles: handles))
        #expect(AppDestination.UserTab.list(id: "3").matches(.list(id: "3", title: "a"), handles: handles))
        #expect(!AppDestination.UserTab.list(id: "3").matches(.hashtag(name: "3"), handles: handles))
    }

    /// ハンドルのサーバー名が、つなぐ先のサーバーの名前と違うサーバーでは、ドメインを読めてから、並びのタブと同じ人だと分かる。
    /// ドメインを待つのは、読めば決まりが変わるときだけにする。
    @MainActor
    @Test func matchesLocalPersonOnceDomainIsKnown() {
        let unknown = HandleMatcher(server: "social.example.com", knownDomain: { nil }, loadDomain: { throw URLError(.notConnectedToInternet) })
        let known = HandleMatcher(server: "social.example.com", knownDomain: { "example.com" }, loadDomain: { throw URLError(.notConnectedToInternet) })
        let item = TabItem.profile(accountID: "2", acct: "bob")
        let tab = AppDestination.UserTab.profile(acct: "bob@example.com")
        #expect(!tab.matches(item, handles: unknown))
        #expect(tab.needsDomain(toMatch: item, handles: unknown))
        #expect(tab.matches(item, handles: known))
        #expect(!tab.needsDomain(toMatch: item, handles: known))

        #expect(AppDestination.UserTab.profile(acct: "bob@social.example.com").matches(item, handles: unknown))
        #expect(!AppDestination.UserTab.profile(acct: "carol@example.com").needsDomain(toMatch: item, handles: unknown))
        #expect(!AppDestination.UserTab.hashtag(name: "scia").needsDomain(toMatch: item, handles: unknown))
        let hashtagItem = TabItem.accountHashtag(accountID: "2", acct: "bob", name: "scia")
        #expect(AppDestination.UserTab.accountHashtag(acct: "bob@example.com", name: "scia").needsDomain(toMatch: hashtagItem, handles: unknown))
        #expect(!AppDestination.UserTab.accountHashtag(acct: "bob@example.com", name: "cat").needsDomain(toMatch: hashtagItem, handles: unknown))
    }

    /// URLの人のリストは、誰のリストかを省いたら自分のリストにする。逆に、開いているリストからは同じURLを作る。
    @Test(arguments: [
        (AppDestination.AccountList.followers(accountID: nil), AccountListKind.followers(accountID: "50")),
        (.following(accountID: nil), .following(accountID: "50")),
        (.followers(accountID: "9"), .followers(accountID: "9")),
        (.following(accountID: "9"), .following(accountID: "9")),
        (.endorsements(accountID: "9"), .endorsements(accountID: "9")),
        (.favourited(statusID: "123"), .favouritedBy("123")),
        (.reblogged(statusID: "123"), .rebloggedBy("123")),
        (.emojiReactioned(statusID: "123", name: "👍"), .emojiReactionedBy("123", name: "👍")),
        (.muted, .mutes),
        (.blocked, .blocks),
    ])
    func accountListOpensItsKind(list: AppDestination.AccountList, kind: AccountListKind) {
        #expect(list.kind(myID: "50") == kind)
        if list != .followers(accountID: nil), list != .following(accountID: nil) {
            #expect(AppDestination(accountList: kind) == .accounts(list))
        }
    }
}
