import Foundation
import Observation
import os

/// 投稿欄で書いているアカウントを替える手順と、書いているアカウントのサーバーで返信先と引用元を探す手順。決まりはdocs/compose.mdの「アカウントを変えるとき」にある。
///
/// 返信先と引用元は書いているアカウントのサーバーの投稿なので、替えた先のサーバーで見つけてから替える。見つからないか引用できなければ、元のアカウントのまま残して伝える。
/// 書いているアカウントからログアウトしたときは残せないので、ウィンドウのアカウントに戻してから探し、見つからないか引用できなければ外して伝える。
/// 探している途中の返信先と引用元は、付いているものと同じに扱う。探している間にまた替えたときに、返信のつもりの投稿が新しい投稿として送られたり、探し終わらずに送れないままになったりしないようにするため。
///
/// 画面一式を作るときに1つ作る。入れた下書きの返信先と引用元を読むのと、書いているほかのアカウントからログアウトしたときに戻すのは、作っておけば自分で始める。
@MainActor
public final class WritingAccountSwitcher<Thumbnail: Sendable> {
    /// 投稿を探すサーバー。
    private struct Server: Sendable {
        let credential: Credential
        /// そのサーバーの引用の決まりを読む。
        let loadQuotes: @MainActor @Sendable () async throws -> QuoteRules
        /// ほかのサーバーの投稿を、URIで探す。
        let lookUp: @MainActor @Sendable (Status) async -> OtherAccount.Lookup
        /// そのサーバーの投稿を、IDで読む。
        let load: @Sendable (Status.ID) async throws -> Status
    }

    /// 替えた先のサーバーで読んだもの。
    private struct Search: Sendable {
        /// 入れた下書きの返信先か引用元を、元のサーバーで読んだ結果。
        var inserted: Result<Status, any Error>?
        var quotes: Result<QuoteRules, any Error>
        /// 替えた先で返信先か引用元を探した結果。返信先も引用元もなければnil。
        var target: OtherAccount.Lookup?
    }

    /// 探した投稿を付けるか、付けられない理由。
    private enum Attachment {
        case attach(Status)
        case refuse(ErrorPresentation)
    }

    private let composer: ComposeModel<Thumbnail>
    private let session: AccountSession
    private let home: ComposeAccount<Thumbnail>
    private let accounts: SignedInAccounts
    private let makeAccount: @MainActor (SignedInAccount) -> ComposeAccount<Thumbnail>
    private let onFailure: @MainActor (ActionFailure) -> Void
    private let tasks: TaskScope
    private let lookup: LatestLookup
    private let logger = SciaLog.logger(category: "compose")

    /// - Parameters:
    ///   - session: ウィンドウのアカウント。
    ///   - home: ウィンドウのアカウントとして書くときの送り先。
    ///   - accounts: ログインしているアカウント。
    ///   - makeAccount: ほかのアカウントとして書くときの送り先を作る。
    ///   - tasks: 探している間の所有者。閉じたら探すのをやめる。閉じたあとは、次の画面一式のものが`rebind()`で探し直す。
    ///   - slowAfter: 待ち始めてから長引いたとみなすまでの時間（`onSlowChange`）。
    ///   - onFailure: 替えられなかったか、返信先か引用元を外したときに呼ぶ。返信のつもりの投稿が、気づかないまま新しい投稿として送られないよう、必ず伝える。
    public init(
        composer: ComposeModel<Thumbnail>,
        session: AccountSession,
        home: ComposeAccount<Thumbnail>,
        accounts: SignedInAccounts,
        makeAccount: @escaping @MainActor (SignedInAccount) -> ComposeAccount<Thumbnail>,
        tasks: TaskScope,
        clock: any Clock<Duration> = SystemTime.clock,
        slowAfter: @escaping @MainActor () -> Duration,
        onFailure: @escaping @MainActor (ActionFailure) -> Void
    ) {
        self.composer = composer
        self.session = session
        self.home = home
        self.accounts = accounts
        self.makeAccount = makeAccount
        self.onFailure = onFailure
        self.tasks = tasks
        lookup = LatestLookup(clock: clock) { slowAfter() }
        tasks.onClose { [weak lookup] in lookup?.cancel() }
        composer.onTargetInserted = { [weak self] in self?.findPendingTarget() }
        // このセッションのアカウントからのログアウトは、ウィンドウが画面一式を作り直して`rebind()`を呼ぶ。
        tasks.run(.display) { [weak self] in
            for await ids in Observations({ accounts.signedInIDs }) {
                guard let self else { return }
                let writingID = self.composer.writingAccountID
                if let ids, writingID != self.home.id, !ids.contains(writingID) {
                    rebind()
                }
            }
        }
    }

    /// 探すのが長引いているか。
    public var isSlow: Bool { lookup.isSlow }

    /// `isSlow`が変わったときに呼ぶ。待っていることを知らせるチップを出し入れするのに使う。
    public var onSlowChange: ((Bool) -> Void)? {
        get { lookup.onSlowChange }
        set { lookup.onSlowChange = newValue }
    }

    /// 「投稿するアカウント」で選択したアカウントに替える。選択し直したら、後から選択したものだけに替える。
    /// 今の公開範囲とローカル限定を替えた先で使えるかは、替えた先のサーバーの機能で決めるので、読み終えてから替える。読めなければ、使えるものまで未選択にするので替えない。
    /// 待っている間は投稿させない。下書きを空にするか入れ替えるか、返信先か引用元を替えるか、ほかの経路でアカウントを替えたら、替えるのをやめる。
    public func choose(_ id: Credential.ID) {
        let inserted = composer.pendingInsertedTarget
        // IDは書いているアカウントのサーバーのものなので、替える前にそこで読む。
        let origin = inserted == nil ? nil : server(composer.writingAccountID)
        // 選択している間にログアウトしたアカウントには替えない。
        guard !tasks.isClosed, let destination = server(id), inserted == nil || origin != nil else { return }
        let target = composer.target
        let pending = composer.beginAccountSwitch()
        lookup.start(.action) { () -> Search in
            var search = Search(quotes: .success(.mastodon))
            if let inserted, let origin {
                search.inserted = await Self.result { try await origin.load(inserted.id) }
            }
            search.quotes = await Self.result { try await destination.loadQuotes() }
            if case .success = search.quotes, let status = target?.status ?? (try? search.inserted?.get()) {
                search.target = await destination.lookUp(status)
            }
            return search
        } isStillWanted: {
            true
        } completion: { [weak self] result in
            guard let self, let search = try? result.get() else { return }
            defer { composer.onTargetResolved() }
            guard composer.pendingAccountSwitch == pending, composer.pendingInsertedTarget == inserted,
                  composer.target?.status.displayed.uri == target?.status.displayed.uri, let account = account(id)
            else {
                composer.cancelAccountSwitch(pending)
                findPendingTarget()
                return
            }
            finish(search, pending, to: account, on: destination, isReply: target?.isReply ?? inserted?.isReply ?? true, inserted: inserted)
        }
    }

    /// 画面一式を作り直したときに、下書きをこの画面一式のアカウントに再接続する。前の画面一式を閉じてから呼ぶ。
    public func rebind() {
        switch composer.rebind(home: home, writing: account(composer.writingAccountID)) {
        case .awaitingSwitch:
            choose(home.id)
        case .returned(let lost):
            if let lost {
                drop(isReply: lost.isReply, reason: ErrorPresentation(message: SessionTexts.cannotSee(username: session.credential.username, isReply: lost.isReply), code: nil))
            }
            findPendingTarget()
        case .kept, .followed, .discarded:
            // 前の画面一式で探し始めたものは、画面一式を閉じたときに止まっている。
            findPendingTarget()
        }
    }

    private func finish(
        _ search: Search, _ pending: ComposeModel<Thumbnail>.PendingAccountSwitch, to account: ComposeAccount<Thumbnail>, on server: Server, isReply: Bool,
        inserted: ComposeModel<Thumbnail>.InsertedTarget?
    ) {
        if let inserted, case .failure(let error) = search.inserted {
            composer.resolveInsertedTarget(nil, for: inserted)
            drop(isReply: isReply, reason: ErrorPresentation(error))
        }
        let other = account.id == home.id ? nil : account
        let refusal: ErrorPresentation
        switch search.quotes {
        case .failure(let error):
            refusal = ErrorPresentation(error)
        case .success(let quotes):
            guard let target = search.target else {
                composer.finishAccountSwitch(pending, to: other)
                return
            }
            switch attachment(target, isReply: isReply, quotes: quotes, on: server) {
            case .attach(let found):
                composer.finishAccountSwitch(pending, to: other, replyTo: isReply ? found : nil, quoteTarget: isReply ? nil : found)
                return
            case .refuse(let reason):
                refusal = reason
            }
        }
        composer.cancelAccountSwitch(pending)
        logger.info("compose: writing account not switched")
        onFailure(ActionFailure(title: SessionTexts.Failure.switchWritingAccount, reason: refusal, style: .chip(recording: nil)))
        // 替えるために止めた、元のアカウントのサーバーで探す処理を始め直す。
        findPendingTarget()
    }

    /// 投稿を読み込むのを待っている返信先か引用元があれば、書いているアカウントのサーバーで探して付ける。見つからないか引用できなければ、外して伝える。
    private func findPendingTarget() {
        let inserted = composer.pendingInsertedTarget
        let dropped = composer.pendingRetarget
        guard !tasks.isClosed, let isReply = inserted?.isReply ?? dropped?.isReply, let server = server(composer.writingAccountID) else { return }
        lookup.start(.action) { () -> (OtherAccount.Lookup, QuoteRules) in
            // 引用できるかは、そのサーバーの引用の決まりで決めるので、読み終えてから探す。
            let quotes = isReply ? nil : try? await server.loadQuotes()
            let found: OtherAccount.Lookup = if let inserted {
                switch await Self.result({ try await server.load(inserted.id) }) {
                case .success(let status): .found(status)
                case .failure(let error): .failed(error)
                }
            } else if let dropped {
                await server.lookUp(dropped.status)
            } else {
                .notFound
            }
            return (found, quotes ?? .mastodon)
        } isStillWanted: { [composer] in
            // 探している間に返信先を付け替えるか下書きを捨てていたら、もう待っていない。
            composer.pendingInsertedTarget == inserted && composer.pendingRetarget?.status.displayed.uri == dropped?.status.displayed.uri
        } completion: { [weak self] result in
            guard let self, let (lookup, quotes) = try? result.get() else { return }
            defer { composer.onTargetResolved() }
            var found: Status?
            var refusal: ErrorPresentation?
            switch attachment(lookup, isReply: isReply, quotes: quotes, on: server) {
            case .attach(let status): found = status
            case .refuse(let reason): refusal = reason
            }
            if let inserted {
                composer.resolveInsertedTarget(found, for: inserted)
            } else {
                composer.resolvePendingRetarget(found)
            }
            if let refusal {
                drop(isReply: isReply, reason: refusal)
            }
        }
    }

    /// 引用元は、そのサーバーで引用できなければ付けない。フォロワーだけが引用できる投稿などで、アカウントによって断られるため。引用に対応していないサーバーでも付けない。
    private func attachment(_ lookup: OtherAccount.Lookup, isReply: Bool, quotes: QuoteRules, on server: Server) -> Attachment {
        let credential = server.credential
        switch lookup {
        case .found(let status):
            guard isReply || quotes.availability(of: status, myAccountID: credential.accountID)?.canQuote == true else {
                return .refuse(ErrorPresentation(message: SessionTexts.cannotQuote(username: credential.username), code: nil))
            }
            return .attach(status)
        case .notFound:
            return .refuse(ErrorPresentation(message: SessionTexts.cannotSee(username: credential.username, isReply: isReply), code: nil))
        case .failed(let error):
            return .refuse(ErrorPresentation(error))
        }
    }

    private func drop(isReply: Bool, reason: ErrorPresentation) {
        logger.info("compose: target dropped")
        onFailure(ActionFailure(title: SessionTexts.Failure.droppedTarget(isReply: isReply), reason: reason, style: .chip(recording: nil)))
    }

    /// `id`のアカウントとして書くときの送り先。ログアウトしていればnil。
    private func account(_ id: Credential.ID) -> ComposeAccount<Thumbnail>? {
        id == home.id ? home : accounts.signedInAccount(id).map(makeAccount)
    }

    /// `id`のアカウントのサーバー。ログアウトしていればnil。
    private func server(_ id: Credential.ID) -> Server? {
        guard id == home.id else {
            return accounts.signedInAccount(id).map { signedIn in
                Server(
                    credential: signedIn.credential,
                    loadQuotes: { try await signedIn.account.loadedCapabilities().quotes },
                    lookUp: { await signedIn.account.lookup($0) },
                    load: { [client = signedIn.client] in try await client.status($0) }
                )
            }
        }
        let client = session.client
        return Server(
            credential: session.credential,
            loadQuotes: { [session] in try await session.loadedCapabilities().quotes },
            lookUp: { status in
                guard let uri = status.displayed.uri else { return .notFound }
                do {
                    // 検索はURIに近いほかの投稿を返すことがあるので、URIが同じ投稿だけを使う。違う投稿に返信しないため。
                    let results = try await client.search(uri, category: .statuses, resolve: true, limit: 5).statuses
                    return results.map(\.displayed).first { $0.uri == uri }.map { .found($0) } ?? .notFound
                } catch {
                    return .failed(error)
                }
            },
            load: { try await client.status($0) }
        )
    }

    private nonisolated static func result<Value>(_ work: () async throws -> Value) async -> Result<Value, any Error> {
        do {
            return .success(try await work())
        } catch {
            return .failure(error)
        }
    }
}
