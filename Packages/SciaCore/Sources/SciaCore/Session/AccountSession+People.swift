public import Foundation
import os

/// ハンドルやリンクから人を探すところ。決まりはdocs/profile.mdの「プロフィールを開くまで」にある。
extension AccountSession {
    /// ハンドルが同じ人を指すかの、このアカウントのサーバーでの比べ方。
    public var handles: HandleMatcher {
        HandleMatcher(server: credential.server, knownDomain: { [settings] in settings.userDisplayDomain }, loadDomain: { [weak self] in
            guard let self else { throw CancellationError() }
            return try await userDisplayDomain()
        })
    }

    /// ハンドル（`user@domain`。先頭の`@`はあってもよい）の人を探す。自分のサーバーが知らない人も、相手のサーバーに問い合わせて探す。
    /// サーバーは、完全に一致する人がいないと似た名前の人を返すことがある。書かれたハンドルの人でなければ、見つからなかったものとして`ProfileNotFound`を投げる。次に求められたら、もう一度探す。
    /// 書かれたハンドルの人か確かめられなければ、見つからなかったことにはせず、確かめられなかった理由を投げる。
    public func account(handle acct: String) async throws -> Account {
        let handle = String(acct.trimmingPrefix("@"))
        let (client, accounts) = (client, accounts)
        let mayNeedDomain = handles.mayNeedDomain(toFind: handle)
        let found = try await accounts.resolve(handle: handle, isRequested: { try await isAccount($0, writtenAs: handle) }) {
            if mayNeedDomain {
                // 見つけてから`isAccount(_:writtenAs:)`で聞くと、開くのがその応答の分だけ遅れるので、探すのと並べて聞いておく。
                await accounts.askExactID(handle: handle) { try await client.lookupAccount(handle) }
            }
            return try await client.resolveAccount(handle)
        }
        guard let found else {
            logger.info("profile not found acct=\(handle, privacy: .private(mask: .hash))")
            throw ProfileNotFound(acct: acct)
        }
        return found
    }

    /// 探して見つかった`found`が、ハンドル`handle`の人か。
    /// サーバーのドメインをまだ読めていなくて、分かっている名前だけでは決まらなければ、ドメインの応答を待たず、そのハンドルの人をサーバーに聞いて決める。聞けなければドメインを読んで比べ、それも読めなければ理由を投げる。
    private func isAccount(_ found: Account, writtenAs handle: String) async throws -> Bool {
        let (client, handles) = (client, handles)
        if handles.matchesByKnownNames(found.acct, handle) { return true }
        guard handles.needsDomain(found.acct, handle) else { return false }
        do {
            return try await accounts.exactID(handle: handle) { try await client.lookupAccount(handle) } == found.id
        } catch {
            return try await handles.matches(found.acct, handle)
        }
    }

    /// プロフィールのページのURL（本文や自己紹介のメンションのリンク）の人を探す。自分のサーバーが知らない人も、相手のサーバーに問い合わせて探す。見つからなければnil。
    public func account(at url: URL) async throws -> Account? {
        let client = client
        let found = try await accounts.resolve(profileURL: url) { try await client.resolveAccount(at: url) }
        if found == nil {
            logger.info("profile not found host=\(SciaLog.host(of: url), privacy: .public) url=\(url.absoluteString, privacy: .private(mask: .hash))")
        }
        return found
    }
}

/// ユーザーのメニューの相手を決めて、関係を読むところ。決まりはdocs/menus.mdの「ユーザーのメニュー」にある。
extension AccountSession {
    /// ユーザーのメニューの相手。IDが分かっていれば探さない。リンクから選択した相手はプロフィールのURLかハンドルで探し、見つからなければ`ProfileNotFound`を投げる。
    /// 選択した操作（メンション、ハンドルのコピー、「リストに追加」、リンクの項目）の相手を決めるときは、探している途中に選び直したら後から選んだものだけを使うよう、`LatestLookup.identify(_:finding:completion:)`に渡す。
    /// 関係の項目では、メニューを開くたびに探す（`UserMenuActions.resolveTarget`）。同じ入口に通すと、メニューを開いただけで、待っているメンションやコピーが止まるため。
    public func identity(of target: UserMenuTarget) async throws -> UserIdentity {
        let found: Account
        switch target {
        case .account(let id, let acct):
            return UserIdentity(id: id, acct: acct)
        case .profileURL(let url, let shownAcct):
            guard let account = try await account(at: url) else { throw ProfileNotFound(acct: shownAcct) }
            found = account
        case .handle(let acct):
            found = try await account(handle: acct)
        }
        return UserIdentity(id: found.id, acct: found.acct)
    }

    /// ユーザーのメニューの関係の項目のために、相手との関係を読む。自分のメモを出すため、自分との関係も読む。
    /// - Parameter identity: `identity(of:)`で決めた相手。
    public func relation(of target: UserMenuTarget, identity: UserIdentity) async throws -> UserRelation {
        // リンクの相手は、探すまでIDが分からず、メニューを開いたときにまとめて再読み込みできないので、ここで再読み込みする。
        if case .account = target {} else {
            relationships.reload([identity.id], purpose: .action)
        }
        guard let relationship = try await relationships.relationship(identity.id) else {
            throw ProfileNotFound(acct: identity.acct)
        }
        return UserRelation(accountID: identity.id, acct: identity.acct, relationship: relationship)
    }

    /// 相手のIDが分かっていて、自分か、関係をキャッシュしている相手なら、その関係。メニューを組むときに、読まずにその場で関係の項目を組むのに使う。
    public func knownRelation(of target: UserMenuTarget) -> KnownRelation? {
        relationships.known(target, myID: credential.accountID)
    }

    /// その人を自動翻訳の対象外にしているか。自動翻訳を使えないかオフなら、ユーザーのメニューに項目を出さないのでnil。
    public func isExcludedFromAutoTranslation(acct: String) -> Bool? {
        guard translations != nil, settings.isAutoTranslationEnabled else { return nil }
        return settings.isExcludedFromAutoTranslation(acct: acct, localServer: credential.server)
    }

    /// その人を自動翻訳の対象外にするか、対象に戻す。
    /// - Returns: 済んだことを知らせるチップの文言。
    public func excludeFromAutoTranslation(_ isExcluded: Bool, acct: String) -> String {
        settings.setExcludedFromAutoTranslation(isExcluded, acct: acct, localServer: credential.server)
        return SessionTexts.autoTranslation(handle: credential.handle(ofAcct: acct), isExcluded: isExcluded)
    }
}

extension UserMenuActions {
    /// `session`のアカウントで見ているユーザーのメニューの動き。相手を探すこと、関係を読むこと、自動翻訳の対象外かどうか、「別のアカウントで」に並べるアカウントは、`session`から取る。
    /// 投稿欄やシートを開くこと、済んだことと失敗を出すことは画面によって違うので、UIが渡す。どれも渡し忘れると選択しても何も起きないので、既定値を置かない。
    @MainActor
    public init(
        session: AccountSession,
        mention: @escaping @MainActor (UserMenuTarget) -> Void,
        copy: @escaping @MainActor (UserMenuTarget, UserHandlePart, _ notify: @escaping @MainActor () -> Void) -> Void,
        changeRelation: @escaping @MainActor (UserRelationChange, UserRelation) -> Void,
        editNote: @escaping @MainActor (UserRelation) -> Void,
        report: @escaping @MainActor (_ accountID: String, _ acct: String, _ statusID: String?) -> Void,
        addToList: @escaping @MainActor (UserMenuTarget) -> Void,
        editDisplay: @escaping @MainActor (UserMenuTarget) -> Void,
        excludeFromAutoTranslation: @escaping @MainActor (Bool, _ acct: String) -> Void,
        performAsOtherAccount: @escaping @MainActor (OtherAccount, OtherAccountUserAction) -> Void,
        logIn: @escaping @MainActor (RequestAccount) -> Void,
        findProfileURL: @escaping @MainActor (UserMenuTarget, _ proceed: @escaping @MainActor (URL) -> Void) -> Void
    ) {
        self.init(
            mention: mention,
            copy: copy,
            localServer: session.credential.server,
            resolveTarget: { try await session.identity(of: $0) },
            loadRelation: { try await session.relation(of: $0, identity: $1) },
            knownRelation: { session.knownRelation(of: $0) },
            // 関係をキャッシュしていない人は、開いたメニューがこの再読み込みを待つので、操作として送る。
            reloadRelations: { session.relationships.reload($0, purpose: .action) },
            changeRelation: changeRelation,
            editNote: editNote,
            report: report,
            addToList: addToList,
            editDisplay: editDisplay,
            isExcludedFromAutoTranslation: { session.isExcludedFromAutoTranslation(acct: $0) },
            excludeFromAutoTranslation: excludeFromAutoTranslation,
            accounts: session.accounts,
            otherAccounts: { session.otherAccounts },
            performAsOtherAccount: performAsOtherAccount,
            logIn: logIn,
            findProfileURL: findProfileURL
        )
    }
}

extension AccountRelationships {
    /// 相手のIDが分かっていて、自分か、関係をキャッシュしている相手なら、その関係。
    func known(_ target: UserMenuTarget, myID: String) -> KnownRelation? {
        guard case .account(let id, let acct) = target else { return nil }
        let relation = self[id].map { UserRelation(accountID: id, acct: acct, relationship: $0) }
        guard id != myID else { return .myself(relation) }
        return relation.map { .relation($0) }
    }
}

extension LatestLookup {
    /// ユーザーのメニューで選択した操作の相手を決めて、`completion`に渡す。どの項目も同じ入口に通し、探している途中に選び直したら、後から選んだものだけを使う。
    /// 相手のIDが分かっていれば、探さずにその場で渡す。前に選択したものの待ちは、このときも止める。
    /// - Parameter find: 相手を探す処理（`AccountSession.identity(of:)`）。
    public func identify(_ target: UserMenuTarget, finding find: @escaping @Sendable () async throws -> UserIdentity, completion: @escaping @MainActor (Result<UserIdentity, any Error>) -> Void) {
        if case .account(let id, let acct) = target {
            cancel()
            completion(.success(UserIdentity(id: id, acct: acct)))
            return
        }
        start(.action, find, isStillWanted: { true }, completion: completion)
    }
}

/// 人のリストの見出しの下に出す、誰のリストかのハンドル。決まりはdocs/account-list.mdにある。
extension AccountSession {
    /// 誰のリストかのハンドル（`@acct`）。自分のリストか、その人を受け取っていれば、読まずに分かる。
    /// 誰のものでもないリスト（投稿をお気に入りした人など）と、まだ受け取っていない人のリストではnil。まだ受け取っていない人の分は`loadOwnerHandle(of:)`で読む。
    public func ownerHandle(of list: AccountListKind) -> String? {
        guard let id = list.ownerID else { return nil }
        if id == credential.accountID { return "@\(credential.username)" }
        return accounts.account(id).map { "@\($0.acct)" }
    }

    /// 誰のリストかのハンドル。まだ受け取っていない人なら読む。誰のものでもないリストと、読めなかったときはnil。
    public func loadOwnerHandle(of list: AccountListKind) async -> String? {
        if let known = ownerHandle(of: list) { return known }
        guard let id = list.ownerID else { return nil }
        return await accounts.load([id])[id].map { "@\($0.acct)" }
    }
}
