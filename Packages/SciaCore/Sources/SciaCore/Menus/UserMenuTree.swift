public import Foundation

/// ユーザーのメニューの項目を選択したときの操作。
public enum UserMenuCommand: Sendable {
    case url(URLMenuCommand)
    /// 文字のままのハンドルで、相手を探してプロフィールのURLを決めてから、URLの項目を行う。
    case urlAfterFinding(URLMenuAction)
    case openProfile
    /// 投稿欄で、カーソルの位置に`@acct`を入れる。
    case mention
    /// ハンドルかその一部をコピーする。
    case copy(UserHandlePart)
    /// 関係の項目で選んだ変更を送る。
    case changeRelation(UserRelationChange, UserRelation)
    /// 相手のプロフィールに書く、自分にしか見えないメモのシートを開く。
    case editNote(UserRelation)
    /// 通報のシートを開く。投稿のメニューから開いたときは、添えられる相手の投稿のIDを渡す。
    case report(accountID: String, acct: String, statusID: String?)
    /// その人をどのリストに入れるかを選ぶシートを開く。
    case addToList
    case editDisplay
    /// 「別のアカウントで」の、ほかのアカウントとしての操作。
    case otherAccount(OtherAccount, OtherAccountUserAction)
    /// ログアウトされたアカウントにログインし直す。「別のアカウントで」で、そのアカウントで人を探せなかったときに出す。
    case logIn(RequestAccount)
    /// その人の投稿を自動翻訳の対象外にするか、対象に戻す。
    case excludeFromAutoTranslation(Bool, acct: String)
    /// このメニューの並び順を設定する画面を開く。
    case customize
}

/// ユーザーのメニューの、メンション、ハンドルとその一部のコピー、関係の項目で使う相手。
public enum UserMenuTarget: Sendable {
    /// APIの`Account`や`mentions`から取ったIDと`acct`。そのまま使える。
    case account(id: String, acct: String)
    /// 本文や自己紹介のメンションのリンク。APIの`mentions`にないリンクでは、パーサーはリンクの文字列を`acct`の代わりにするが、
    /// Mastodonはほかのサーバーのユーザーでもリンクの文字列からサーバー名を省くため、そのままでは別のユーザーを指す。プロフィールのURLでアカウントを引いて`acct`を決める。
    /// - Parameter shownAcct: 見つからなかったときのエラーに出す、リンクの文字列から取った名前。
    case profileURL(URL, shownAcct: String)
    /// 文字のまま書かれたハンドル（`user@domain`）。ハンドルでアカウントを引く。
    case handle(String)
}

/// ユーザーのメニューを出す相手。
public struct UserMenuSubject: Sendable {
    /// 見出しと、サブメニューにせず直接並べるときの名前に出す`acct`。
    public let acct: String
    /// URLの項目で扱う、プロフィールのページのURL。
    public let url: URL?
    /// メンション、ハンドルをコピー、関係の項目で使う相手。
    public let target: UserMenuTarget

    public init(_ user: MenuUser) {
        acct = user.acct
        url = user.url
        target = .account(id: user.id, acct: user.acct)
    }

    /// 本文や自己紹介のメンションのリンク。相手は、プロフィールのURLで探す。
    public init(mentionLink url: URL, acct: String) {
        self.acct = acct
        self.url = url
        target = .profileURL(url, shownAcct: acct)
    }

    /// プロフィールの文章に文字のまま書かれたハンドル。相手は、ハンドルで探す。URLは探すまで分からない。
    public init(handle acct: String) {
        self.acct = acct
        url = nil
        target = .handle(acct)
    }

    /// ほかのアカウントのサーバーでこの相手を探す値。プロフィールのURLがあればURLで、文字のままのハンドルならハンドルで探す。どちらもなければnil。
    var personLookup: AccountLookup? {
        if case .handle(let acct) = target { return .acct(acct) }
        return url.map(AccountLookup.profileURL)
    }

    /// 相手のID。リンクのメンションでは、探すまで分からないのでnil。
    public var id: String? {
        if case .account(let id, _) = target { id } else { nil }
    }
}

/// ユーザーのメニューの、投稿欄とログイン中のサーバーに頼る項目（メンション、ハンドルとその一部のコピー、関係の項目）の動き。項目は`UserMenuTree`が組む。
/// セッションが作り、画面を組み立てる側が渡す。渡されていない画面では、これらの項目を出さない。
public struct UserMenuActions {
    /// 投稿欄で、カーソルの位置に`@acct`を入れる。
    public let mention: @MainActor (UserMenuTarget) -> Void
    /// ハンドルかその一部をコピーし、コピーできたら`notify`を呼ぶ。
    public let copy: @MainActor (UserMenuTarget, UserHandlePart, _ notify: @escaping @MainActor () -> Void) -> Void
    /// ログインしているサーバーの名前。同じサーバーのユーザーの`acct`にはサーバー名がないので、コピーの項目のサブテキストで補う。
    public let localServer: String
    /// 相手のIDと`acct`を決める。リンクのメンションは、プロフィールのURLから探す。見つからなければ投げる。
    public let resolveTarget: @MainActor (UserMenuTarget) async throws -> UserIdentity
    /// `resolveTarget`で決めた相手と自分の関係を読む。相手が自分でも読む。キャッシュした関係を再読み込みしている途中なら、それを待つ。
    public let loadRelation: @MainActor (UserMenuTarget, UserIdentity) async throws -> UserRelation?
    /// ローカルで分かっている相手との関係。相手のIDが分からないか、関係をキャッシュしていなければnil。
    /// リンクのメンションでは、相手を探し終えたあとにも呼ぶ。探している間にメニューを閉じても呼ぶので、メニューと一緒に捨てるものを中で使わない。
    public let knownRelation: @MainActor (UserMenuTarget) -> KnownRelation?
    /// 相手たちとの関係をまとめて1回で再読み込みし、キャッシュする。自分のメモを出すため、自分も含める。
    public let reloadRelations: @MainActor ([String]) -> Void
    /// 関係の項目で選んだ変更を送る。取り消しにくい変更は、確かめてから送る。
    public let changeRelation: @MainActor (UserRelationChange, UserRelation) -> Void
    /// 相手のプロフィールに書く、自分にしか見えないメモのシートを開く。
    public let editNote: @MainActor (UserRelation) -> Void
    /// 通報のシートを開く。投稿のメニューから開いたときは、添えられる相手の投稿のIDを渡す。
    public let report: @MainActor (_ accountID: String, _ acct: String, _ statusID: String?) -> Void
    /// その人をどのリストに入れるかを選ぶシートを開く。リンクのメンションは、相手を探してから開く。
    public let addToList: @MainActor (UserMenuTarget) -> Void
    public let editDisplay: @MainActor (UserMenuTarget) -> Void
    /// その人を自動翻訳の対象外にしているか。自動翻訳を使えないかオフなら、項目を出さないのでnil。
    public let isExcludedFromAutoTranslation: @MainActor (_ acct: String) -> Bool?
    /// その人を自動翻訳の対象外にするか、対象に戻す。
    public let excludeFromAutoTranslation: @MainActor (Bool, _ acct: String) -> Void
    /// セッションで読んだアカウント。メンションされたユーザーのように、アバターのURLがローカルにない相手のアバターを出すのに使う。
    public let accounts: AccountCache
    /// 「別のアカウントで」に並べる、ログインしているほかのアカウント。メニューを組むたびに呼ぶので、通信を起こさない。
    public let otherAccounts: @MainActor () -> [OtherAccount]
    /// 「別のアカウントで」で選んだ操作を、そのアカウントとして行う。
    public let performAsOtherAccount: @MainActor (OtherAccount, OtherAccountUserAction) -> Void
    /// ログアウトされたアカウントにログインし直す。
    public let logIn: @MainActor (RequestAccount) -> Void
    /// 相手を探してプロフィールのURLを決め、`proceed`に渡す。決められなければ知らせて、`proceed`を呼ばない。
    public let findProfileURL: @MainActor (UserMenuTarget, _ proceed: @escaping @MainActor (URL) -> Void) -> Void

    public init(
        mention: @escaping @MainActor (UserMenuTarget) -> Void,
        copy: @escaping @MainActor (UserMenuTarget, UserHandlePart, _ notify: @escaping @MainActor () -> Void) -> Void,
        localServer: String,
        resolveTarget: @escaping @MainActor (UserMenuTarget) async throws -> UserIdentity,
        loadRelation: @escaping @MainActor (UserMenuTarget, UserIdentity) async throws -> UserRelation?,
        knownRelation: @escaping @MainActor (UserMenuTarget) -> KnownRelation?,
        reloadRelations: @escaping @MainActor ([String]) -> Void,
        changeRelation: @escaping @MainActor (UserRelationChange, UserRelation) -> Void,
        editNote: @escaping @MainActor (UserRelation) -> Void,
        report: @escaping @MainActor (_ accountID: String, _ acct: String, _ statusID: String?) -> Void,
        addToList: @escaping @MainActor (UserMenuTarget) -> Void,
        editDisplay: @escaping @MainActor (UserMenuTarget) -> Void,
        isExcludedFromAutoTranslation: @escaping @MainActor (_ acct: String) -> Bool? = { _ in nil },
        excludeFromAutoTranslation: @escaping @MainActor (Bool, _ acct: String) -> Void = { _, _ in },
        accounts: AccountCache,
        otherAccounts: @escaping @MainActor () -> [OtherAccount] = { [] },
        performAsOtherAccount: @escaping @MainActor (OtherAccount, OtherAccountUserAction) -> Void = { _, _ in },
        logIn: @escaping @MainActor (RequestAccount) -> Void = { _ in },
        findProfileURL: @escaping @MainActor (UserMenuTarget, _ proceed: @escaping @MainActor (URL) -> Void) -> Void = { _, _ in }
    ) {
        self.mention = mention
        self.isExcludedFromAutoTranslation = isExcludedFromAutoTranslation
        self.excludeFromAutoTranslation = excludeFromAutoTranslation
        self.copy = copy
        self.localServer = localServer
        self.resolveTarget = resolveTarget
        self.loadRelation = loadRelation
        self.knownRelation = knownRelation
        self.reloadRelations = reloadRelations
        self.changeRelation = changeRelation
        self.editNote = editNote
        self.report = report
        self.addToList = addToList
        self.editDisplay = editDisplay
        self.accounts = accounts
        self.otherAccounts = otherAccounts
        self.performAsOtherAccount = performAsOtherAccount
        self.logIn = logIn
        self.findProfileURL = findProfileURL
    }
}

/// ユーザーのメニュー。投稿のメニューのサブメニュー、アバターや人のリストの行、本文や自己紹介のメンション、プロフィール画面の「…」で、同じ並びから組む。
/// 決まりはdocs/menus.mdの「ユーザーのメニュー」にある。項目の名前、並び、出す条件、見出しはここだけが知る。
/// 選択したときの動き（共有のシートを出す起点、プロフィールを開く先）と、人のアバターの画像は、出す場所が決める。
///
/// メニューを開くときは、`open(groups:avatar:)`か`openOnProfileScreen(groups:)`で組む。投稿のメニューの中のサブメニューは、`StatusMenuTree`が組む。
@MainActor
public struct UserMenuTree {
    public let subject: UserMenuSubject
    /// セッションの、メンション、ハンドルをコピー、関係の項目を組むもの。nilなら、これらの項目を出さない。
    public let actions: UserMenuActions?
    /// 開く場所の設定。メニューを組むときの値で決める。
    public let linkBrowser: LinkBrowser
    /// 通報に添えられる投稿。Mastodonは通報する相手の投稿しか添えられないため、メニューを開いた投稿を相手が書いたときだけ渡す。
    public var reportableStatusID: String?
    /// 「別のアカウントで」の中の並び。ユーザーメニューをほかのメニューの中に出すときの並び（`submenuGroups`）を渡す。nilなら、組む並びを使う。
    public var otherAccountGroups: MenuLayout<UserMenuItem>.Groups?

    public init(subject: UserMenuSubject, actions: UserMenuActions?, linkBrowser: LinkBrowser, reportableStatusID: String? = nil) {
        self.subject = subject
        self.actions = actions
        self.linkBrowser = linkBrowser
        self.reportableStatusID = reportableStatusID
    }

    /// 投稿のメニューに置く、`@acct`のサブメニュー。サブメニューの項目にその人のアバターを付け、中の「プロフィール」はアイコンのままにする。同じ顔が2つ並ばないようにするため。
    /// カスタマイズのほかの中身が1つで、「その他」にカスタマイズのほかに何もなければ、サブメニューにせず「@acctのプロフィール」のように直接並べ、カスタマイズは出さない。出す項目がなければnil。
    /// 関係の再読み込みは、投稿のメニューに出る人をまとめて1回で頼むため、ここでは頼まない。
    /// - Parameter avatar: その人のアバター。nilならアバターを付けない。
    func submenu(groups: MenuLayout<UserMenuItem>.Groups, avatar: MenuAvatar?) -> MenuNode<UserMenuCommand>? {
        // 関係の項目は読んでから中身が決まり、名前に相手を入れられないため、1つだけでもサブメニューにする。
        let others = groups.excludingCustomize
        // 「別のアカウントで」も、名前に相手を入れられないため同じ。
        if others.more.isEmpty, others.main.count == 1, let only = others.main.first?.items, only.count == 1, !only[0].isRelation, only[0] != .otherAccounts {
            // サブメニューの項目に付けるアイコンがないので、「プロフィール」にその人のアバターを付ける。
            return Items(tree: self, groups: others, inSubmenu: false, offersProfile: true, profileAvatar: avatar).nodes(for: only[0]).first
        }
        let children = nodes(groups: groups, offersProfile: true, profileAvatar: nil)
        guard !children.isEmpty else { return nil }
        let heading = UserHeading(acct: subject.acct)
        return .submenu(heading.title, subtitle: heading.subtitle, icon: avatar.map { .avatar($0, fallbackSymbol: nil) }, children)
    }

    /// 単独で出すメニュー（アバターや人のリストの行、本文や自己紹介のメンション）を開くときの中身。メニューを開くたびに1回呼ぶ。出す項目がなければnil。
    /// 中身は、キャッシュしている関係でその場で組む。次に開いたときのために、その人との関係と、ほかのアカウントのアバターとその人との関係を、ここで再読み込みする。
    /// - Parameter avatar: 「プロフィール」に付けるその人のアバター。出せなければアイコンを付ける。
    public func open(groups: MenuLayout<UserMenuItem>.Groups, avatar: MenuAvatar?) -> MenuNode<UserMenuCommand>? {
        let root = menu(groups: groups, avatar: avatar)
        reload(groups: groups)
        return root
    }

    /// プロフィール画面のナビゲーションバーの「…」に出すメニューを開くときの中身。`open(groups:avatar:)`と同じく、開くたびに1回呼び、次に開いたときのために再読み込みする。
    /// 開いているプロフィールを開くだけの「プロフィール」は出さない。見出しも置かない。開いているプロフィールの人のメニューなので、見れば分かるため。出す項目がなければnil。
    public func openOnProfileScreen(groups: MenuLayout<UserMenuItem>.Groups) -> MenuNode<UserMenuCommand>? {
        let root = profileScreenMenu(groups: groups)
        reload(groups: groups)
        return root
    }

    /// `groups`で組んだメニューを開いたときの再読み込み。
    /// その人との関係は、関係で中身が変わる項目を出しているときだけ読む。リンクのメンションは、相手を探すまでIDが分からないので、ここでは読まず、相手を探したあとに関係を読むところ（`UserMenuActions.loadRelation`）で再読み込みする。
    func reload(groups: MenuLayout<UserMenuItem>.Groups) {
        Self.refreshOtherAccounts(of: [self], groups: groups)
        guard let id = subject.id, groups.needsRelationship else { return }
        actions?.reloadRelations([id])
    }

    /// 単独で出すメニューの中身。サブメニューの項目がないので、「プロフィール」にその人のアバターを付ける。
    /// 単独で出すメニューの見出しでは、UIKitがサブタイトルを描かないため、サーバー名を2行目に置く。
    func menu(groups: MenuLayout<UserMenuItem>.Groups, avatar: MenuAvatar?) -> MenuNode<UserMenuCommand>? {
        let children = nodes(groups: groups, offersProfile: true, profileAvatar: avatar)
        guard !children.isEmpty else { return nil }
        let heading = UserHeading(acct: subject.acct)
        return .submenu(heading.subtitle.map { "\(heading.title)\n\($0)" } ?? heading.title, children)
    }

    func profileScreenMenu(groups: MenuLayout<UserMenuItem>.Groups) -> MenuNode<UserMenuCommand>? {
        let children = nodes(groups: groups, offersProfile: false, profileAvatar: nil)
        return children.isEmpty ? nil : .submenu("", children)
    }

    /// プロフィールのハンドルを選択したときのメニュー。コピーの項目を、並びの設定によらず決まった順に出す。
    /// 見出しは置かない。選択したハンドルのそばに出て、項目のサブテキストで中身が分かるため。出す項目がなければnil。
    public func handleMenu() -> MenuNode<UserMenuCommand>? {
        let groups = MenuLayout<UserMenuItem>.Groups(main: [.init(UserMenuItem.copyItems)], more: [])
        let children = nodes(groups: groups, offersProfile: false, profileAvatar: nil)
        return children.isEmpty ? nil : .submenu("", children)
    }

    private func nodes(groups: MenuLayout<UserMenuItem>.Groups, offersProfile: Bool, profileAvatar: MenuAvatar?) -> [MenuNode<UserMenuCommand>] {
        let items = Items(tree: self, groups: groups, inSubmenu: true, offersProfile: offersProfile, profileAvatar: profileAvatar)
        return groups.nodes { items.nodes(for: $0) }
    }

    /// メニューを1回組む間の、項目ごとの組み方。
    @MainActor
    private struct Items {
        let tree: UserMenuTree
        /// 組む並び。「別のアカウントで」の中の並びを決めるのに使う。
        let groups: MenuLayout<UserMenuItem>.Groups
        /// 見出しのあるメニューに並べる。falseなら、投稿のメニューに直接並べるため、名前に相手を入れる。
        let inSubmenu: Bool
        let offersProfile: Bool
        /// 「プロフィール」に付けるアバター。nilならアイコンを付ける。
        let profileAvatar: MenuAvatar?
        /// メニューを1回開く間、関係の項目で分け合う、相手の探し方と関係の読み方。
        let load: UserRelationLoad?
        let failureSlots: RelationFailureSlots

        init(tree: UserMenuTree, groups: MenuLayout<UserMenuItem>.Groups, inSubmenu: Bool, offersProfile: Bool, profileAvatar: MenuAvatar?) {
            self.tree = tree
            self.groups = groups
            self.inSubmenu = inSubmenu
            self.offersProfile = offersProfile
            self.profileAvatar = profileAvatar
            load = tree.actions.map { UserMenuTree.relationLoad(for: tree.subject.target, actions: $0) }
            // 知らせる項目は、組む並びから決める。1項目だけ組むときに、出さない項目で知らせて空のメニューにならないため。
            // リンクのメンションは相手を探す必要があるので、通報も探すのを待って出す。
            failureSlots = groups.relationFailureSlots(waitsForReport: tree.subject.id == nil)
        }

        func nodes(for item: UserMenuItem) -> [MenuNode<UserMenuCommand>] {
            let subject = tree.subject
            if let action = item.urlAction {
                if case .handle = subject.target, tree.actions != nil {
                    return [.action(inSubmenu ? action.title : UserMenuTree.inlineTitle(of: action, acct: subject.acct), icon: .symbol(action.symbolName), .urlAfterFinding(action))]
                }
                var node = action.node(title: inSubmenu ? nil : UserMenuTree.inlineTitle(of: action, acct: subject.acct), url: subject.url, linkBrowser: tree.linkBrowser).map(UserMenuCommand.url)
                // コピーされる文字を、選ぶ前に見えるようにする。
                if action == .copyLink {
                    node.subtitle = subject.url?.absoluteString
                }
                return [node]
            }
            switch item {
            case .profile:
                guard offersProfile else { return [] }
                let icon: MenuIcon = profileAvatar.map { .avatar($0, fallbackSymbol: item.symbolName) } ?? .symbol(item.symbolName)
                return [.action(inSubmenu ? item.title : String(localized: "@\(subject.acct)のプロフィール", bundle: .module), icon: icon, .openProfile)]
            case .mention:
                guard tree.actions != nil else { return [] }
                return [.action(inSubmenu ? item.title : String(localized: "@\(subject.acct)にメンション", bundle: .module), icon: .symbol(item.symbolName), .mention)]
            case .copyHandle, .copyUsername, .copyServer:
                guard let actions = tree.actions, let part = item.handlePart else { return [] }
                // コピーされる文字を、選ぶ前に見えるようにする。メンションのリンクは、選ぶまで相手を探さないので出せない。
                var subtitle: String?
                if case .account(_, let acct) = subject.target {
                    subtitle = UserHandle(acct: acct, localServer: actions.localServer).text(of: part)
                }
                return [.action(inSubmenu ? item.title : String(localized: "@\(subject.acct)の\(item.title)", bundle: .module), subtitle: subtitle, icon: .symbol(item.symbolName), .copy(part))]
            case .addToList:
                guard tree.actions != nil else { return [] }
                return [.action(inSubmenu ? item.title : String(localized: "@\(subject.acct)をリストに追加", bundle: .module), icon: .symbol(item.symbolName), .addToList)]
            case .editDisplay:
                guard tree.actions != nil else { return [] }
                return [.action(inSubmenu ? item.title : UserDisplayTexts.edit(acct: subject.acct), icon: .symbol(item.symbolName), .editDisplay)]
            case .autoTranslation:
                // リンクのメンションと文字のままのハンドルは、選ぶまで相手を探さず、対象外かが分からないので出さない。
                guard case .account(_, let acct) = subject.target, let isExcluded = tree.actions?.isExcludedFromAutoTranslation(acct) else { return [] }
                return [.action(inSubmenu ? item.title : String(localized: "@\(subject.acct)を自動翻訳", bundle: .module), icon: .symbol(item.symbolName), isSelected: !isExcluded, .excludeFromAutoTranslation(!isExcluded, acct: acct))]
            case .follow, .showReblogs, .notify, .endorse, .note, .mute, .block, .blockDomain, .report:
                guard let actions = tree.actions, let load else { return [] }
                return tree.relationNodes(item, actions: actions, load: load, failureSlots: failureSlots)
            case .otherAccounts:
                guard let actions = tree.actions else { return [] }
                return tree.otherAccountsMenu(item, actions: actions, groups: groups).map { [$0] } ?? []
            case .customize:
                return [.action(item.title, icon: .symbol(item.symbolName), .customize)]
            // 共通の項目は、上で中身から組んだ。
            case .copyLink, .share, .openInBrowser, .openInDefaultBrowser, .openInAppSafari:
                return []
            }
        }
    }

    private static func inlineTitle(of action: URLMenuAction, acct: String) -> String {
        switch action {
        case .copyLink: String(localized: "@\(acct)のリンクをコピー", bundle: .module, comment: "サブメニューにせず投稿のメニューに直接並べるときの、ユーザー向け共通項目の名前。")
        case .share: String(localized: "@\(acct)を共有", bundle: .module, comment: "サブメニューにせず投稿のメニューに直接並べるときの、ユーザー向け共通項目の名前。")
        case .openInBrowser: String(localized: "@\(acct)をブラウザで開く", bundle: .module, comment: "サブメニューにせず投稿のメニューに直接並べるときの、ユーザー向け共通項目の名前。")
        case .openInDefaultBrowser: String(localized: "@\(acct)をデフォルトのブラウザで開く", bundle: .module, comment: "サブメニューにせず投稿のメニューに直接並べるときの、ユーザー向け共通項目の名前。")
        case .openInAppSafari: String(localized: "@\(acct)をアプリ内のSafariで開く", bundle: .module, comment: "サブメニューにせず投稿のメニューに直接並べるときの、ユーザー向け共通項目の名前。")
        }
    }
}

// MARK: - 関係の項目

extension UserMenuTree {
    /// 関係の項目。関係をキャッシュしている相手は、キャッシュした関係でその場で組む。
    /// キャッシュしていない相手は、読む間は読み込み中の行を出し、読んでから中身を渡す。開く途中のサブメニューで中身が変わると動きが崩れるため、
    /// メニューを開いたときに出る人の関係をまとめて再読み込みし（`reloadRelations`）、次からはキャッシュした関係で組めるようにしている。
    /// 自分には、自分用の書き置きに使えるメモだけを出す。読めなかったら、`failureSlots`の項目にだけ無効の行で知らせ、ほかの項目は何も出さない。項目ごとに同じ行が並ばないようにするため。
    /// 通報は関係で中身が変わらないため、関係を待たずに出す。リンクのメンションのように相手を探す必要があるときは、探してから出す。
    func relationNodes(_ item: UserMenuItem, actions: UserMenuActions, load: UserRelationLoad, failureSlots: RelationFailureSlots) -> [MenuNode<UserMenuCommand>] {
        let reportableStatusID = reportableStatusID
        switch actions.knownRelation(subject.target) {
        case .myself(let relation):
            guard item == .note else { return [] }
            if let relation {
                return Self.relationNodes(item, relation: relation)
            }
            return [.deferred {
                do {
                    guard let relation = try await load.value else { return [] }
                    return Self.relationNodes(item, relation: relation)
                } catch {
                    // 自分に出す関係の項目はメモだけなので、知らせる場所を選ばずにメモの場所で知らせる。
                    return [Self.relationFailureNode]
                }
            }]
        case .relation(let relation):
            return Self.relationNodes(item, relation: relation, reportableStatusID: reportableStatusID)
        case nil:
            break
        }
        if item == .report {
            return reportNodes(actions: actions, load: load, showsFailure: failureSlots.resolve == .report)
        }
        return [.deferred {
            do {
                guard let relation = try await load.value else { return [] }
                // リンクのメンションは、探すまで自分かどうか分からない。
                if item != .note, case .myself = actions.knownRelation(.account(id: relation.accountID, acct: relation.acct)) {
                    return []
                }
                return Self.relationNodes(item, relation: relation, reportableStatusID: reportableStatusID)
            } catch {
                // 相手を探せなかったのか、探せて関係だけ読めなかったのかで、知らせる場所が違う。探した結果は分け合っているので、もう一度探しはしない。
                let resolved = (try? await load.identity) != nil
                return item == (resolved ? failureSlots.relation : failureSlots.resolve) ? [Self.relationFailureNode] : []
            }
        }]
    }

    /// 関係をキャッシュしていない相手の通報。相手のIDが分かっていればその場で出し、相手を探すときは探してから出す。自分には出さない。
    private func reportNodes(actions: UserMenuActions, load: UserRelationLoad, showsFailure: Bool) -> [MenuNode<UserMenuCommand>] {
        let reportableStatusID = reportableStatusID
        func node(_ identity: UserIdentity) -> MenuNode<UserMenuCommand> {
            .action(UserMenuItem.report.title, icon: .symbol(UserMenuItem.report.symbolName), .report(accountID: identity.id, acct: identity.acct, statusID: reportableStatusID))
        }
        if case .account(let id, let acct) = subject.target {
            return [node(UserIdentity(id: id, acct: acct))]
        }
        return [.deferred {
            do {
                let identity = try await load.identity
                if case .myself = actions.knownRelation(.account(id: identity.id, acct: identity.acct)) {
                    return []
                }
                return [node(identity)]
            } catch {
                return showsFailure ? [Self.relationFailureNode] : []
            }
        }]
    }

    /// 関係を読めなかったことを伝える、無効の行。
    private static var relationFailureNode: MenuNode<UserMenuCommand> {
        .action(String(localized: "関係を読み込めませんでした", bundle: .module), icon: .symbol("exclamationmark.triangle"), isEnabled: false, nil)
    }

    /// メニューを1回開く間、同じユーザーの項目で分け合う、相手の探し方と関係の読み方。
    static func relationLoad(for target: UserMenuTarget, actions: UserMenuActions) -> UserRelationLoad {
        UserRelationLoad {
            try await actions.resolveTarget(target)
        } load: { identity in
            try await actions.loadRelation(target, identity)
        }
    }

    /// 関係に合わせた項目。出さないときは空。
    /// ブロックしているか、されているときは、フォローもフォローの設定もできないため出さない。フォローの設定は、フォロー中かリクエスト中の相手にだけ出す。
    /// - Parameter reportableStatusID: 通報に添えられる投稿。
    public static func relationNodes(_ item: UserMenuItem, relation: UserRelation, reportableStatusID: String? = nil) -> [MenuNode<UserMenuCommand>] {
        let relationship = relation.relationship
        func node(_ title: String, _ symbolName: String?, isDestructive: Bool = false, isSelected: Bool = false, _ change: UserRelationChange) -> MenuNode<UserMenuCommand> {
            .action(title, icon: symbolName.map(MenuIcon.symbol), isDestructive: isDestructive, isSelected: isSelected, .changeRelation(change, relation))
        }
        let blocked = relationship.blocking || relationship.blockedBy
        let followsOrRequests = relationship.following || relationship.requested
        switch item {
        case .follow:
            guard !blocked else { return [] }
            if relationship.following { return [node(String(localized: "フォローを外す", bundle: .module), "person.badge.minus", .unfollow)] }
            if relationship.requested { return [node(String(localized: "フォローリクエストを取り消す", bundle: .module), "person.badge.clock", .cancelFollowRequest)] }
            return [node(item.title, "person.badge.plus", .follow)]
        case .showReblogs:
            guard !blocked, followsOrRequests else { return [] }
            return [node(item.title, "arrow.2.squarepath", isSelected: relationship.showingReblogs, .showReblogs(!relationship.showingReblogs))]
        case .notify:
            guard !blocked, followsOrRequests else { return [] }
            return [node(item.title, "bell", isSelected: relationship.notifying, .notify(!relationship.notifying))]
        case .endorse:
            // サーバーは、フォローしていない相手の紹介を断る。リクエスト中もまだフォローしていない。
            guard !blocked, relationship.following else { return [] }
            return [node(relationship.endorsed ? String(localized: "プロフィールから外す", bundle: .module) : String(localized: "プロフィールで紹介する", bundle: .module), item.symbolName, .endorse(!relationship.endorsed))]
        case .note:
            // ブロックしていてもメモは書ける。
            return [.action(relationship.note.isEmpty ? item.title : AccountNoteTexts.edit, icon: .symbol(item.symbolName), .editNote(relation))]
        case .mute:
            if relationship.muting { return [node(String(localized: "ミュートを解除", bundle: .module), "speaker.wave.2", .unmute)] }
            return [.submenu(item.title, icon: .symbol(item.symbolName), UserRelationChange.muteDurations.map { choice in
                node(choice.title, nil, .mute(choice.duration))
            })]
        case .block:
            if relationship.blocking { return [node(String(localized: "ブロックを解除", bundle: .module), "hand.raised.slash", .unblock)] }
            return [node(item.title, "hand.raised", isDestructive: true, .block)]
        case .blockDomain:
            // 同じサーバーの人の`acct`にはドメインがなく、自分のサーバーはブロックできない。
            guard let domain = UserHandle.domain(ofAcct: relation.acct) else { return [] }
            if relationship.domainBlocking { return [node(UserRelationChange.unblockDomainTitle(domain), "network", .unblockDomain(domain))] }
            return [node(UserRelationChange.blockDomainTitle(domain), item.symbolName, isDestructive: true, .blockDomain(domain))]
        case .report:
            return [.action(item.title, icon: .symbol(item.symbolName), .report(accountID: relation.accountID, acct: relation.acct, statusID: reportableStatusID))]
        case .profile, .mention, .copyHandle, .copyUsername, .copyServer, .copyLink, .share, .openInBrowser, .openInDefaultBrowser, .openInAppSafari, .addToList, .autoTranslation, .editDisplay, .otherAccounts, .customize:
            return []
        }
    }
}

// MARK: - 別のアカウントで

extension UserMenuTree {
    /// 「別のアカウントで」の中に出さない項目。どのアカウントで行っても同じ結果になるものと、「別のアカウントで」そのもの。
    static let otherAccountExcludedItems = StatusMenuTree.sameForEveryAccountUserItems.union([.otherAccounts])

    /// 「別のアカウントで」の中の並び。
    private func otherAccountInnerGroups(_ groups: MenuLayout<UserMenuItem>.Groups) -> MenuLayout<UserMenuItem>.Groups {
        (otherAccountGroups ?? groups).excluding(Self.otherAccountExcludedItems)
    }

    /// 「別のアカウントで」のサブメニュー。アカウントを選んだ先に、そのアカウントから見たこの人のユーザーメニューを出す。決まりはdocs/other-accounts.mdにある。
    /// 探す手がかり（プロフィールのURLかハンドル）のない人は、ほかのサーバーで探せないので出さない。MastodonのAPIでは、アカウントの`url`はnullを取りうる。
    fileprivate func otherAccountsMenu(_ item: UserMenuItem, actions: UserMenuActions, groups: MenuLayout<UserMenuItem>.Groups) -> MenuNode<UserMenuCommand>? {
        guard let lookup = subject.personLookup else { return nil }
        let inner = otherAccountInnerGroups(groups)
        guard !(inner.main + inner.more).isEmpty else { return nil }
        return OtherAccount.accountsMenu(actions.otherAccounts(), title: item.title, symbolName: item.symbolName) { account in
            otherAccountNodes(for: lookup, as: account, groups: inner)
        }
    }

    /// `account`から見たこの人のユーザーメニュー。前に見つけた人ならすぐ組み、まだなら開いてからそのサーバーで探す。
    private func otherAccountNodes(for lookup: AccountLookup, as account: OtherAccount, groups: MenuLayout<UserMenuItem>.Groups) -> [MenuNode<UserMenuCommand>] {
        if let found = account.person(lookup) {
            return otherAccountItems(for: found, as: account, groups: groups)
        }
        return [.deferred { [self] in
            switch await account.lookUpPerson(lookup) {
            case .found(let found):
                // 関係の項目は、この読み込みを待って中身を渡す。
                if groups.needsRelationship {
                    account.reloadRelations([found.id])
                }
                return otherAccountItems(for: found, as: account, groups: groups)
            case .notFound:
                return [.action(String(localized: "このアカウントからは見つからないユーザーです", bundle: .module), nil)]
            case .failed(let error):
                return OtherAccount.lookupFailureNodes(title: String(localized: "ユーザーを探せませんでした", bundle: .module), error: error, logIn: UserMenuCommand.logIn)
            }
        }]
    }

    /// そのサーバーで見つけた人`found`のユーザーメニューを、`account`として組む。
    /// 通報には投稿を添えない。添えられる投稿のIDは今のアカウントのサーバーのもので、そのアカウントのサーバーでは使えないため。
    private func otherAccountItems(for found: Account, as account: OtherAccount, groups: MenuLayout<UserMenuItem>.Groups) -> [MenuNode<UserMenuCommand>] {
        let tree = UserMenuTree(subject: UserMenuSubject(.account(found)), actions: account.userActions, linkBrowser: linkBrowser)
        return tree.nodes(groups: groups, offersProfile: false, profileAvatar: nil).map { node in
            node.map { command in
                // 組む並びから、ほかのアカウントでは行わない項目を除いているので、ほかの命令は来ない。
                OtherAccountUserAction(command, id: found.id, acct: found.acct).map { .otherAccount(account, $0) } ?? command
            }
        }
    }

    /// 「別のアカウントで」を出す並びなら、ほかのアカウントのアバターを読み、前に見つけた`trees`の人たちとの関係を、ほかのアカウントごとにまとめて1回で再読み込みする。
    /// メニューを開くときだけ呼ぶ。組むたびに呼ぶと、スクロールで投稿を組むたびにほかのサーバーへ通信するため。
    /// - Parameters:
    ///   - trees: メニューに出る人のメニュー。投稿のメニューのように、1つのメニューに何人も出るときは、全員分を渡す。
    ///   - groups: メニューを組んだ並び。
    static func refreshOtherAccounts(of trees: [UserMenuTree], groups: MenuLayout<UserMenuItem>.Groups) {
        guard let actions = trees.lazy.compactMap(\.actions).first, (groups.main + groups.more).contains(where: { $0.items.contains(.otherAccounts) }) else { return }
        guard trees.contains(where: { $0.subject.personLookup != nil }) else { return }
        let relationTrees = trees.filter { $0.otherAccountInnerGroups(groups).needsRelationship }
        for account in actions.otherAccounts() {
            account.loadProfile()
            var seen: Set<String> = []
            let ids = relationTrees.compactMap(\.subject.personLookup).compactMap(account.person).map(\.id).filter { seen.insert($0).inserted }
            account.reloadRelations(ids)
        }
    }
}
