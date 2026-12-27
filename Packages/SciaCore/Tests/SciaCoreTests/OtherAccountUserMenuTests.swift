import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// ユーザーのメニューの「別のアカウントで」を確かめる。決まりはdocs/other-accounts.mdにある。
@MainActor
struct OtherAccountUserMenuTests {
    private struct Failure: Error {}

    private static let aliceURL = URL(string: "https://remote.example/@alice")
    /// 今のアカウントのサーバーでの相手。
    private let alice = Account(id: "1", username: "alice", acct: "alice@remote.example", displayName: "Alice", avatar: nil, url: aliceURL)
    /// ほかのアカウントのサーバーでの、同じ相手。
    private let otherAlice = Account(id: "500", username: "alice", acct: "alice@remote.example", displayName: "Alice", avatar: nil, url: aliceURL)

    private func account(
        _ username: String = "bob",
        search: @escaping @Sendable (String) async throws -> [Status] = { _ in [] },
        resolveAccount: @escaping @Sendable (URL) async throws -> Account? = { _ in nil },
        relationships: @escaping @Sendable ([String]) async throws -> [Relationship] = { ids in ids.map { Relationship(id: $0) } },
        resolveHandle: @escaping @Sendable (String) async throws -> Account? = { _ in nil },
        accountDomain: @escaping @Sendable () async throws -> String = { throw Failure() }
    ) throws -> OtherAccount {
        let credential = Credential(instance: try #require(URL(string: "https://other.example")), accessToken: "token", clientID: "id", clientSecret: "secret", accountID: "50", username: username)
        let operations = OtherAccount.Operations(
            search: search,
            interactions: StatusInteractions.Operations(
                favourite: { _ in throw Failure() }, unfavourite: { _ in throw Failure() },
                reblog: { _, _ in throw Failure() }, unreblog: { _ in throw Failure() },
                bookmark: { _ in throw Failure() }, unbookmark: { _ in throw Failure() },
                muteConversation: { _ in throw Failure() }, unmuteConversation: { _ in throw Failure() },
                pin: { _ in throw Failure() }, unpin: { _ in throw Failure() },
                addEmojiReaction: { _, _, _ in throw Failure() }, removeEmojiReaction: { _, _, _ in throw Failure() }
            ),
            profile: { throw Failure() },
            relationships: relationships,
            changeRelation: { _, _ in throw Failure() },
            resolveAccount: resolveAccount,
            deleteStatus: { _ in throw Failure() },
            capabilities: { throw Failure() },
            resolveHandle: resolveHandle,
            accountDomain: accountDomain
        )
        return OtherAccount(credential: credential, operations: operations, tasks: TaskScope(), accessToken: { "token" }) { .fixture() }
    }

    private func actions(_ accounts: [OtherAccount]) -> UserMenuActions {
        UserMenuActions(
            mention: { _ in }, copy: { _, _, _ in }, localServer: "example.social",
            resolveTarget: { _ in throw CancellationError() }, loadRelation: { _, _ in nil }, knownRelation: { _ in nil }, reloadRelations: { _ in },
            changeRelation: { _, _ in }, editNote: { _ in }, report: { _, _, _ in }, addToList: { _ in }, editDisplay: { _ in }, accounts: AccountCache { _ in [] },
            otherAccounts: { accounts }
        )
    }

    private let groups = MenuLayout<UserMenuItem>.Groups(main: [.init([.profile, .copyHandle, .mention, .addToList]), .init([.follow, .mute]), .init([.otherAccounts])], more: [])

    /// `user`のユーザーのメニューの「別のアカウントで」の項目。
    private func otherAccountsNode(_ user: Account? = nil, accounts: [OtherAccount]) -> MenuNode<UserMenuCommand>? {
        var tree = UserMenuTree(subject: UserMenuSubject(.account(user ?? alice)), actions: actions(accounts), linkBrowser: .inApp)
        // タップや長押しに割り当てたときのように「別のアカウントで」だけを組んでも、中身はユーザーのメニューの並びで組む。
        tree.otherAccountGroups = groups
        return tree.menu(groups: .single(.otherAccounts), avatar: nil)?.flattenedChildren.first
    }

    /// 開いてから読む中身を、中の読み込みも含めて読む。
    private func loaded(_ nodes: [MenuNode<UserMenuCommand>]) async -> [MenuNode<UserMenuCommand>] {
        var result: [MenuNode<UserMenuCommand>] = []
        for node in nodes {
            switch node.content {
            case .deferred(let load): result += await loaded(await load())
            case .group(let children, let row): result.append(.group(await loaded(children), row: row))
            default: result.append(node)
            }
        }
        return result
    }

    /// ほかのアカウントがなければ出さない。1つなら「@usernameで」を直に置き、2つ以上ならアカウントごとのサブメニューを並べる。
    /// プロフィールのURLのない人は、ほかのサーバーで探せないので出さない。
    @Test func listsOtherAccounts() throws {
        let bob = try account("bob")
        let carol = try account("carol")

        #expect(otherAccountsNode(accounts: []) == nil)
        #expect(otherAccountsNode(Account(id: "2", username: "dave", acct: "dave", displayName: "", avatar: nil, url: nil), accounts: [bob]) == nil)
        let single = try #require(otherAccountsNode(accounts: [bob]))
        #expect(MenuNodeTests.describe([single]) == "@bobで[…]")
        #expect(single.subtitle == "other.example")
        let both = try #require(otherAccountsNode(accounts: [bob, carol]))
        #expect(MenuNodeTests.describe([both]) == "別のアカウントで[@bob[…],@carol[…]]")
    }

    /// 自動翻訳は、どのアカウントでも同じ対象外を切り替えるので、「別のアカウントで」の中に出さない。ほかに中身がなければ、「別のアカウントで」も出さない。
    @Test func autoTranslationAloneDoesNotShowOtherAccounts() throws {
        var tree = UserMenuTree(subject: UserMenuSubject(.account(alice)), actions: actions([try account("bob")]), linkBrowser: .inApp)
        tree.otherAccountGroups = MenuLayout<UserMenuItem>.Groups(main: [.init([.profile, .autoTranslation]), .init([.otherAccounts])], more: [])
        #expect(tree.menu(groups: .single(.otherAccounts), avatar: nil)?.flattenedChildren.first == nil)
    }

    /// 選んだアカウントのサーバーでプロフィールのURLで相手を探し、そのアカウントから見た関係で項目を組む。どのアカウントでも同じ結果になる項目と、「別のアカウントで」は出さない。
    /// 見つけた相手はキャッシュし、次はすぐ組む。
    @Test func buildsUserMenuAsOtherAccount() async throws {
        let otherAlice = otherAlice
        let resolved = Mutex<[URL]>([])
        let bob = try account(resolveAccount: { url in
            resolved.withLock { $0.append(url) }
            return otherAlice
        }, relationships: { ids in ids.map { Relationship(id: $0, following: true) } })
        let tree = UserMenuTree(subject: UserMenuSubject(.account(alice)), actions: actions([bob]), linkBrowser: .inApp)
        let menu = try #require(tree.menu(groups: groups, avatar: nil))
        let bobMenu = try #require(menu.flattenedChildren.first { $0.title == "@bobで" })

        let items = await loaded(bobMenu.children)
        #expect(MenuNodeTests.describe(items) == "メンション,リストに追加|フォローを外す,ミュート[無期限,5分,30分,1時間,6時間,1日,3日,7日]")
        let unfollow = try #require(items.flatMap(\.flattenedChildren).first { $0.title == "フォローを外す" })
        guard case .otherAccount(let actor, .relation(.unfollow, let relation)) = unfollow.command else {
            Issue.record("ほかのアカウントとしてフォローを外す命令になっていません")
            return
        }
        #expect(actor === bob)
        #expect(relation.accountID == "500")
        #expect(resolved.withLock { $0 } == [Self.aliceURL].compactMap(\.self))

        // 見つけた相手と関係をキャッシュしているので、次は探さずにすぐ組む。
        let again = try #require(tree.menu(groups: groups, avatar: nil)?.flattenedChildren.first { $0.title == "@bobで" })
        #expect(MenuNodeTests.describe(again.children) == "メンション,リストに追加|フォローを外す,ミュート[無期限,5分,30分,1時間,6時間,1日,3日,7日]")
        #expect(resolved.withLock { $0.count } == 1)
    }

    /// 既定の並びで「別のアカウントで」を出したときも、どのアカウントでも同じ結果になる項目のほかをすべて出す。
    @Test func buildsWholeDefaultLayout() async throws {
        let otherAlice = otherAlice
        let bob = try account(resolveAccount: { _ in otherAlice })
        let layout = UserMenuItem.defaultLayout.groups
        var tree = UserMenuTree(subject: UserMenuSubject(.account(alice)), actions: actions([bob]), linkBrowser: .inApp)
        tree.otherAccountGroups = layout
        let menu = try #require(tree.menu(groups: .single(.otherAccounts), avatar: nil)?.flattenedChildren.first)
        #expect(MenuNodeTests.describe(await loaded(menu.children)) == "メンション|フォロー,リストに追加|ミュート[無期限,5分,30分,1時間,6時間,1日,3日,7日],ブロック!,remote.exampleをブロック!,通報|メモを追加")
    }

    /// メンションとリストに追加は、そのアカウントのサーバーでの相手のIDとハンドルで行う。
    @Test func mentionAndListUseIDsOnOtherServer() async throws {
        let otherAlice = otherAlice
        let bob = try account(resolveAccount: { _ in otherAlice })
        let node = try #require(otherAccountsNode(accounts: [bob]))
        let items = await loaded(node.children).flatMap(\.flattenedChildren)
        func action(_ title: String) throws -> OtherAccountUserAction {
            let item = try #require(items.first { $0.title == title })
            guard case .otherAccount(_, let action) = item.command else { throw Failure() }
            return action
        }
        guard case .addToList(let id, let acct) = try action("リストに追加") else {
            Issue.record("リストに追加の命令になっていません")
            return
        }
        #expect(id == "500")
        #expect(acct == "alice@remote.example")
        guard case .mention(let mentioned) = try action("メンション") else {
            Issue.record("メンションの命令になっていません")
            return
        }
        #expect(mentioned == "alice@remote.example")
    }

    /// 文字のままのハンドルは、URLが分からないので、ほかのアカウントのサーバーでハンドルで探す。
    @Test func findsPlainHandleAsOtherAccount() async throws {
        let otherAlice = otherAlice
        let asked = Mutex<[String]>([])
        let bob = try account(resolveHandle: { handle in
            asked.withLock { $0.append(handle) }
            return otherAlice
        })
        let tree = UserMenuTree(subject: UserMenuSubject(handle: "Alice@Remote.example"), actions: actions([bob]), linkBrowser: .inApp)
        let bobMenu = try #require(tree.menu(groups: groups, avatar: nil)?.flattenedChildren.first { $0.title == "@bobで" })

        let items = await loaded(bobMenu.children)
        let mention = try #require(items.flatMap(\.flattenedChildren).first { $0.title == "メンション" })
        guard case .otherAccount(let actor, .mention(let acct)) = mention.command else {
            Issue.record("ほかのアカウントとしてメンションする命令になっていません")
            return
        }
        #expect(actor === bob)
        #expect(acct == "alice@remote.example")
        #expect(asked.withLock { $0 } == ["alice@remote.example"])

        // 見つけた相手をキャッシュしているので、大文字と小文字が違っても、次は探さない。
        _ = await bob.lookUpPerson(.acct("ALICE@remote.example"))
        #expect(asked.withLock { $0.count } == 1)
    }

    /// 書かれたハンドルと違う人が返ったら、その人を操作しないよう、見つからなかったことにする。
    @Test func rejectsDifferentPersonForPlainHandle() async throws {
        let other = Account(id: "9", username: "alice_backup", acct: "alice_backup@remote.example", displayName: "", avatar: nil)
        let bob = try account(resolveHandle: { _ in other })
        let tree = UserMenuTree(subject: UserMenuSubject(handle: "alice@remote.example"), actions: actions([bob]), linkBrowser: .inApp)
        let bobMenu = try #require(tree.menu(groups: groups, avatar: nil)?.flattenedChildren.first { $0.title == "@bobで" })

        #expect(MenuNodeTests.describe(await loaded(bobMenu.children)) == "このアカウントからは見つからないユーザーです(無効)")
    }

    /// ほかのアカウントのサーバーの人は、つなぐ先のサーバーの名前（other.example）と違うドメインで書かれていても、そのサーバーのドメインを読んで見分ける。読むのは1回だけにする。
    /// 読めなければ、別の人かもしれないので見つからなかったことにする。
    @Test(arguments: ["example.com", nil])
    func findsLocalPersonByServerDomain(domain: String?) async throws {
        let loads = Mutex(0)
        let bob = try account(resolveHandle: { handle in
            let username = String(handle.prefix { $0 != "@" })
            return Account(id: username, username: username, acct: username, displayName: "", avatar: nil)
        }, accountDomain: {
            loads.withLock { $0 += 1 }
            guard let domain else { throw Failure() }
            return domain
        })

        _ = await bob.lookUpPerson(.acct("alice@example.com"))
        _ = await bob.lookUpPerson(.acct("carol@example.com"))

        #expect(bob.person(.acct("alice@example.com"))?.id == (domain == nil ? nil : "alice"))
        #expect(bob.person(.acct("carol@example.com"))?.id == (domain == nil ? nil : "carol"))
        #expect(loads.withLock { $0 } == (domain == nil ? 2 : 1))
    }

    /// 見つからなければ無効の行で知らせ、探せなければ理由を添えて無効の行で知らせる。
    @Test func showsWhenPersonIsNotFound() async throws {
        let notFound = try #require(otherAccountsNode(accounts: [try account(resolveAccount: { _ in nil })]))
        #expect(MenuNodeTests.describe(await loaded(notFound.children)) == "このアカウントからは見つからないユーザーです(無効)")
        let failed = try #require(otherAccountsNode(accounts: [try account(resolveAccount: { _ in throw URLError(.notConnectedToInternet) })]))
        #expect(MenuNodeTests.describe(await loaded(failed.children)) == "ユーザーを探せませんでした(無効)")
    }

    /// メニューを開くたびに、前に見つけた相手との関係を、そのアカウントで再読み込みする。「別のアカウントで」を組まない並びでは読まない。
    @Test func refreshReloadsRelationOfKnownPerson() async throws {
        let otherAlice = otherAlice
        let fetched = Mutex<[[String]]>([])
        let bob = try account(resolveAccount: { _ in otherAlice }, relationships: { ids in
            fetched.withLock { $0.append(ids) }
            return ids.map { Relationship(id: $0) }
        })
        _ = await bob.lookUpPerson(at: try #require(Self.aliceURL))
        let tree = UserMenuTree(subject: UserMenuSubject(.account(alice)), actions: actions([bob]), linkBrowser: .inApp)

        _ = tree.open(groups: MenuLayout<UserMenuItem>.Groups(main: [.init([.follow])], more: []), avatar: nil)
        _ = tree.open(groups: groups, avatar: nil)
        try await waitUntil { fetched.withLock { $0 } == [["500"]] }
    }

    /// ナビゲーションバーから出すメニューでは、「別のアカウントで」の行そのものを、すべてのアカウントで相手を探し、関係も読み終えてから出す。
    /// 見つからなかったアカウントと探せなかったアカウントも、その結果を中に入れて出す。決まりはdocs/menus.mdの「メニューの単位」にある。
    @Test func barMenuLoadsOtherAccountsBeforeShowing() async throws {
        let otherAlice = otherAlice
        let bob = try account("bob", resolveAccount: { _ in otherAlice }, relationships: { ids in ids.map { Relationship(id: $0, following: true) } })
        let carol = try account("carol", resolveAccount: { _ in nil })
        let dave = try account("dave", resolveAccount: { _ in throw URLError(.notConnectedToInternet) })
        let node = try #require(otherAccountsNode(accounts: [bob, carol, dave]))
        let row = try #require(MenuNode.submenu("", [node]).loadingSubmenusBeforeShowing().children.first)
        guard case .deferred(let load) = row.content else {
            Issue.record("「別のアカウントで」の行を、読み終えてから出していません")
            return
        }
        let loaded = await load()
        #expect(MenuNodeTests.describe(loaded) == "別のアカウントで[@bob[メンション,リストに追加,フォローを外す,ミュート[無期限,5分,30分,1時間,6時間,1日,3日,7日]],@carol[このアカウントからは見つからないユーザーです(無効)],@dave[ユーザーを探せませんでした(無効)]]")
    }

    /// 投稿のメニューに何人も出るときは、前に見つけた人たちとの関係を、ほかのアカウントごとにまとめて1回で再読み込みする。
    @Test func refreshOfStatusMenuUsersBatchesRelationships() async throws {
        let people = (1...3).map { Account(id: "\($0)", username: "user\($0)", acct: "user\($0)@remote.example", displayName: "", avatar: nil, url: URL(string: "https://remote.example/@user\($0)")) }
        let fetched = Mutex<[[String]]>([])
        let bob = try account(resolveAccount: { url in
            people.first { $0.url == url }.map { Account(id: "5\($0.id)", username: $0.username, acct: $0.acct, displayName: "", avatar: nil, url: $0.url) }
        }, relationships: { ids in
            fetched.withLock { $0.append(ids) }
            return ids.map { Relationship(id: $0) }
        })
        for person in people {
            _ = await bob.lookUpPerson(at: try #require(person.url))
        }
        var tree = StatusMenuTree(
            status: Status(
                id: "100", createdAt: Date(timeIntervalSince1970: 100), account: people[0], content: "", spoilerText: "", uri: "https://remote.example/statuses/100", url: nil,
                mentions: people.dropFirst().map { Mention(id: $0.id, username: $0.username, url: $0.url, acct: $0.acct) }
            ),
            notification: nil, now: Date(timeIntervalSince1970: 0), context: .fixture(userActions: actions([bob]))
        ) { _ in nil }
        tree.context.userMenu = MenuLayout<UserMenuItem>.Groups(main: [.init([.follow, .otherAccounts])], more: [])

        #expect(tree.open(groups: MenuLayout<StatusMenuItem>.Groups(main: [.init([.author, .mentionedUsers])], more: []), includesFollowRequest: false) != nil)
        try await waitUntil { !fetched.withLock { $0 }.isEmpty }
        #expect(fetched.withLock { $0 } == [["51", "52", "53"]])
    }

    /// 投稿のメニューのユーザーのサブメニューにも出し、投稿のメニューの「別のアカウントで」の中のユーザーのメニューには出さない。
    @Test func appearsInStatusMenuUserSubmenuButNotInsideOtherAccount() async throws {
        let uri = "https://remote.example/users/alice/statuses/1"
        let otherAlice = otherAlice
        let found = Status(id: "7000", createdAt: Date(timeIntervalSince1970: 100), account: otherAlice, content: "", spoilerText: "", uri: uri, url: nil)
        let bobWithStatus = try account(search: { _ in [found] }, resolveAccount: { _ in otherAlice })
        var tree = StatusMenuTree(
            status: Status(id: "100", createdAt: Date(timeIntervalSince1970: 100), account: alice, content: "", spoilerText: "", uri: uri, url: nil),
            notification: nil, now: Date(timeIntervalSince1970: 0), context: .fixture(userActions: actions([bobWithStatus]))
        ) { _ in nil }
        tree.context.userMenu = MenuLayout<UserMenuItem>.Groups(main: [.init([.follow, .otherAccounts])], more: [])
        tree.context.otherAccounts = [bobWithStatus]
        tree.context.otherAccountGroups = .single(.author)

        let author = try #require(tree.menu(groups: .single(.author), includesFollowRequest: false).root?.flattenedChildren.first)
        #expect(author.flattenedChildren.contains { $0.title == "@bobで" })

        let otherAccount = try #require(tree.menu(groups: .single(.otherAccounts), includesFollowRequest: false).root?.flattenedChildren.first)
        guard case .deferred(let load) = otherAccount.children.first?.content else {
            Issue.record("開いてから投稿を探していません")
            return
        }
        let inner = await load()
        let innerAuthor = try #require(inner.flatMap(\.flattenedChildren).first { $0.title.hasPrefix("@alice") })
        #expect(!innerAuthor.flattenedChildren.contains { $0.title == "@bobで" || $0.title == "別のアカウントで" })
    }
}
