public import Foundation
import os

/// ハンドルやリンクから人を探すところ。決まりはdocs/profile.mdの「プロフィールを開くまで」にある。
extension AccountSession {
    /// ハンドルが同じ人を指すかの、このアカウントのサーバーでの比べ方。
    public var handles: HandleMatcher {
        HandleMatcher(server: credential.server, knownDomain: { [settings] in settings.userDisplayDomain }, loadDomain: { [weak self] in await self?.loadUserDisplayDomain() })
    }

    /// ハンドル（`user@domain`。先頭の`@`はあってもよい）の人を探す。自分のサーバーが知らない人も、相手のサーバーに問い合わせて探す。
    /// サーバーは、完全に一致する人がいないと似た名前の人を返すことがある。書かれたハンドルの人でなければ、見つからなかったものとして`ProfileNotFound`を投げる。次に求められたら、もう一度探す。
    public func account(handle acct: String) async throws -> Account {
        let handle = String(acct.trimmingPrefix("@"))
        let (client, handles) = (client, handles)
        let found = try await accounts.resolve(handle: handle, isRequested: { await handles.matches($0.acct, handle) }) {
            try await client.resolveAccount(handle)
        }
        guard let found else {
            logger.info("profile not found acct=\(handle, privacy: .private(mask: .hash))")
            throw ProfileNotFound(acct: acct)
        }
        return found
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

/// ユーザーのメニューの相手を決めるところ。決まりはdocs/menus.mdの「ユーザーのメニュー」にある。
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
