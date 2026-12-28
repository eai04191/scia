import os

/// アカウント1つ分の、ほかの人との関係（フォロー、ミュート、ブロック、自分のプロフィールでの紹介など）と、それを変える手順。
/// 決まりはdocs/menus.mdの「ユーザーのメニュー」とdocs/moderation-lists.mdにある。
///
/// ウィンドウのアカウントは`AccountSession.relationships`、「別のアカウントで」は`OtherAccount.relationships`を使う。
/// - 読んだ関係はキャッシュする。ユーザーのメニューの関係の項目は、キャッシュした関係でその場で組む。読み込み中の行を出してから中身を差し替えると、開く途中のサブメニューの動きが崩れるため
/// - 変更は`send(_:to:)`で送る。変わったことは、開いているプロフィール（`ProfileModel`）と人のリスト（`AccountListModel`）に伝わるので、どの画面で変えても同じになる
/// - 関係をUIが自分で出すところ（人のリストの行に足すフォローのボタンなど）は、変わったことを`addListener(owner:showing:_:)`で受け取り、ボタンを選択できるかを`changesBeingSent(to:)`で決める
/// - ミュートかブロックをした人の投稿と通知は、`SessionStatuses`に登録した一覧から除かれる
///
/// 同じアカウントを開いているほかのウィンドウには伝わらない。
@MainActor
public final class AccountRelationships {
    /// APIの呼び出し処理。テストでは差し替える。
    struct API: Sendable {
        /// 相手たちとの関係を、まとめて読む。
        var load: @Sendable ([String]) async throws -> [Relationship]
        /// 変更を相手へ送り、変わったあとの関係を返す。サーバーが受け付けたあとに関係を読めなければ、`RelationChangeAppliedError`を投げる。
        var send: @Sendable (UserRelationChange, String) async throws -> Relationship

        init(
            load: @escaping @Sendable ([String]) async throws -> [Relationship],
            send: @escaping @Sendable (UserRelationChange, String) async throws -> Relationship
        ) {
            self.load = load
            self.send = send
        }

        init(client: MastodonClient) {
            self.init(load: { try await client.relationships($0) }, send: { try await client.send($0, to: $1) })
        }
    }

    /// 起きたこと。`addListener(owner:showing:_:)`で受け取る。
    public enum Event: Sendable {
        /// 相手との関係が分かった。変更の応答でも、再読み込みでも届く。前と同じでも届くので、出しているものと比べ、違うときだけ再描画する。
        case updated(Relationship)
        /// そのIDの人へ`send(_:to:)`で送っている途中の変更が、増えたか減った。どの画面で変えても、送り始めたときと、応答が届いて送り終えたときに届く。途中の変更は`changesBeingSent(to:)`で読む。
        /// 送り終えたことは、失敗しても届く。サーバーが受け付けていれば、変わったあとの関係は先に`updated`で届いている。ドメインのブロックを変えたあとに関係を読めなかったときだけは、再読み込みできたときに`updated`で届く。
        case sendingChanged(String)
        /// そのIDの人の、フォロワー数が変わりうる変更をした。応答の関係には数がないので、フォロワー数を出している画面は、アカウントを再読み込みする。
        case followChanged(String)
        /// `send(_:to:)`の応答で、変わったあとの関係が分かった。期間を決めたミュートが明けたときも届き、そのときは`byUser`がfalse。
        /// ミュートとブロックの人のリストが、もう入らない人の行を消すのに使う。別の端末で先に解除してあったことが、フォローなどの応答で分かることもあるので、何を変えても届く。`byUser`がfalseなら、使う人の操作の結果ではないので、見ている位置を動かさない。
        case settled(Relationship, byUser: Bool)
        /// 自分がプロフィールで紹介している人が変わりうる変更をした。フォローの解除とブロックでも、サーバーが紹介を消すので届く（紹介していない相手のときは`send(_:to:trustsCachedEndorsement:)`）。開いている自分のプロフィールは、紹介しているユーザーを再読み込みする。
        case endorsementsChanged
        /// `send(_:to:)`で、そのドメインのブロックを変えた。「ブロックしたドメイン」の画面が再読み込みするのに使う。
        case domainChanged(String)
    }

    /// `send(_:to:)`の結果。
    public enum SendResult: Equatable, Sendable {
        /// サーバーが受け付けた。値は変わったあとの関係。ドメインのブロックを変えたあとに、関係を読めなかったときはnil。
        case sent(Relationship?)
        /// 同じ変更の応答を待っているので、重ねて送らなかった。失敗ではないので、何も知らせない。待っている変更の結果は、先に頼んだ側に渡る。送り終えたことは`Event.sendingChanged`で分かる。
        case alreadySending
    }

    /// `load(_:purpose:)`の結果。求めた人は、どれか1つに入る。
    public struct Loaded: Sendable {
        /// 読めた関係。
        public internal(set) var relationships: [String: Relationship] = [:]
        /// サーバーが返さなかった人。削除の予定や凍結のアカウントは返さない。
        public internal(set) var missing: Set<String> = []
        /// 読めなかった人と、その理由。
        public internal(set) var failures: [String: any Error] = [:]
    }

    private struct Listener {
        weak var owner: AnyObject?
        let shownIDs: @MainActor () -> [String]
        let receive: @MainActor (Event) -> Void
    }

    /// 応答を待っている変更。
    private struct Sending {
        let change: UserRelationChange
        let task: Task<Void, Never>
    }

    private let api: API
    private let cache: RelationshipCache
    private let tasks: TaskScope
    private let closedReason: any Error
    private let statuses: SessionStatuses?
    private let clock: any Clock<Duration>
    private let acct: @MainActor (String) -> String?
    private var listeners: [Listener] = []
    /// 相手のIDごとの、応答を待っている変更。頼まれた順。
    private var sending: [String: [Sending]] = [:]
    private let logger = SciaLog.logger(category: "relationships")

    /// - Parameters:
    ///   - tasks: 変更を送る処理の所有者。閉じたら、走っている変更と再読み込みを止め、以後は何も送らない。
    ///   - closedReason: 閉じたあとに変えようとしたときの失敗の理由。
    ///   - statuses: ミュートかブロックをした人の投稿と通知を除く一覧。「別のアカウントで」では、今のアカウントの一覧を変えないのでnil。
    ///   - clock: 期間を決めたミュートが明けるのを待つ時計。
    ///   - acct: IDから、分かっているハンドルを引く。ドメインのブロックで関係を忘れる人を見分けるのに使う。
    init(
        api: API,
        tasks: TaskScope,
        closedReason: any Error = CancellationError(),
        statuses: SessionStatuses? = nil,
        clock: any Clock<Duration> = SystemTime.clock,
        acct: @escaping @MainActor (String) -> String? = { _ in nil }
    ) {
        self.api = api
        self.tasks = tasks
        self.closedReason = closedReason
        self.statuses = statuses
        self.clock = clock
        self.acct = acct
        let cache = RelationshipCache(fetch: api.load)
        self.cache = cache
        tasks.onClose { [weak cache] in cache?.close() }
        cache.onUpdate = { [weak self] in self?.notify(.updated($0)) }
    }

    /// 起きたことを受け取る。関係をUIが自分で出すところで使う。プロフィール（`ProfileModel`）の表示を変えることと、解除した人の行を人のリスト（`AccountListModel`）から消すことは、モデルが自分で受け取って行う。人のリストの行に足したフォローのボタンは、`AccountListModel`を使っていても、UIが受け取って描く。
    /// - Parameters:
    ///   - owner: 受け取る画面やモデル。弱く持ち、解放されたら呼ばなくなるので、外す手順は要らない。ほかの引数のクロージャで強く参照すると解放されないので、`[weak self]`で参照する。
    ///   - shownIDs: 関係を出している人全員のID。ドメインのブロックを変えるたびに呼ぶので、その時点で並べている人を返す。画面の外の行の人と、続きを読んで増えた人も入れる。
    ///     ドメインのブロックを変えると、そのドメインの人との関係はキャッシュから忘れ、`subscript(_:)`はnilを返す。ここで返した人の分だけは、まとめて再読み込みして`updated`で伝えるので、届くまでは前に出した関係を残す。
    ///     関係を出さないなら省く。
    public func addListener(owner: AnyObject, showing shownIDs: @escaping @MainActor () -> [String] = { [] }, _ receive: @escaping @MainActor (Event) -> Void) {
        listeners.removeAll { $0.owner == nil }
        listeners.append(Listener(owner: owner, shownIDs: shownIDs, receive: receive))
    }

    private func notify(_ event: Event) {
        for listener in listeners where listener.owner != nil {
            listener.receive(event)
        }
    }

    // MARK: - 読む

    /// キャッシュした関係。読んでいなければnil。
    public subscript(accountID: String) -> Relationship? {
        cache[accountID]
    }

    /// `ids`の人の関係を、通信の目的を`purpose`と名乗って、まとめて1回で再読み込みする。終わるのを待たない。これで再読み込みしている途中の人は重ねて送らない。
    /// 読み終えるまでは、キャッシュした関係をそのまま返す。読めなければ、キャッシュした関係を残す。
    public func reload(_ ids: [String], purpose: RequestPurpose) {
        cache.reload(ids, purpose: purpose)
    }

    /// `ids`の人の関係を再読み込みし、読み終えるのを待つ。何人分でも、1人ずつ読まずに、まとめて読む。
    /// 同じ人を読んでいる途中のほかの読み込みは待たない。応答が前後しても、あとから始めたほうの関係が残る。
    public func load(_ ids: [String], purpose: RequestPurpose) async -> Loaded {
        await cache.load(ids, purpose: purpose)
    }

    /// 1人の関係を、呼び出し側が名乗った目的で再読み込みして返す。サーバーが返さなければnil、読めなければ投げる。
    public func reloadRelationship(of id: String) async throws -> Relationship? {
        let loaded = await cache.load([id], purpose: try RequestPurpose.declared())
        if let failure = loaded.failures[id] { throw failure }
        return loaded.relationships[id]
    }

    /// 1人の関係。キャッシュしていればそれを返し、再読み込みしている途中ならそれを待つ。どちらでもなければ読む。サーバーが返さなければnil、読めなければ投げる。
    public func relationship(_ id: String) async throws -> Relationship? {
        try await cache.relationship(id)
    }

    // MARK: - 変える

    /// 関係の変更を送り、結果を待つ。確かめてから送る変更は、呼ぶ前に`Confirmation.relationChange`で確かめる。待っている側の`Task`が止まっても、送り始めた変更は最後まで送る。
    ///
    /// 同じ相手への変更は、選ばれた順に1つずつ送る。同じ変更の応答を待っている間は、重ねて送らずに`alreadySending`を返す。
    /// 応答が届くまでは、サーバーから読める関係も変える前のものなので、メニューを開き直すと同じ項目が出るため。
    /// - Parameter trustsCachedEndorsement: キャッシュした関係で紹介していない相手なら、フォローを外すかブロックしても`Event.endorsementsChanged`を伝えない。別の端末で紹介したあとなど、キャッシュした関係が古いことがあるときは、falseを渡していつも伝える。
    public func send(_ change: UserRelationChange, to id: String, trustsCachedEndorsement: Bool = true) async throws -> SendResult {
        guard !tasks.isClosed else { throw closedReason }
        let waiting = sending[id] ?? []
        // 同じ種類のものを続けて変えたときは、最後に選んだものと比べる。
        guard waiting.last(where: { $0.change.subject == change.subject })?.change != change else { return .alreadySending }
        let previous = waiting.last?.task
        let started = try tasks.startSending(closedReason: closedReason) { [self] in
            defer { didFinishSending(to: id) }
            await previous?.value
            guard !tasks.isClosed else { throw closedReason }
            return try await apply(change, to: id, trustsCachedEndorsement: trustsCachedEndorsement)
        }
        // 始めた処理は、ここで登録し終えてから走る。
        sending[id, default: []].append(Sending(change: change, task: started.task))
        notify(.sendingChanged(id))
        return .sent(try await started.value())
    }

    /// `id`の人へ送っていて、応答を待っている変更。送る順。前の変更の応答を待っていて、まだ送っていないものも入る。変わったら`Event.sendingChanged`が届く。アカウントのセッションを閉じるか、そのアカウントをログアウトしたあとは空になる。
    ///
    /// 関係を変えるボタンの途中の表示は、これで決める。フォローのボタンなら、`UserRelationChange.changesFollow`がtrueの変更がある間、選択できなくする。ほかの画面で選択した変更も入る。
    /// `send(_:to:)`を通さない変更（メモの保存と、「リストに追加」の中のフォロー）は入らない。
    public func changesBeingSent(to id: String) -> [UserRelationChange] {
        // 送り始める前に閉じた変更は、`didFinishSending(to:)`が呼ばれずに残る。
        tasks.isClosed ? [] : sending[id, default: []].map(\.change)
    }

    /// `id`の人へ送っている途中の`change`の応答を待つ。送っていなければ、待たずに戻る。失敗しても戻るだけで、理由は先に頼んだ側に渡る。
    func waitForResponse(to change: UserRelationChange, sentTo id: String) async {
        await sending[id]?.last { $0.change == change }?.task.value
    }

    /// 前の変更を待ってから送るので、終わるのはいつも先頭のもの。
    private func didFinishSending(to id: String) {
        sending[id]?.removeFirst()
        if sending[id]?.isEmpty == true {
            sending[id] = nil
        }
        notify(.sendingChanged(id))
    }

    private func apply(_ change: UserRelationChange, to id: String, trustsCachedEndorsement: Bool) async throws -> Relationship? {
        logger.info("relation change: \(String(describing: change), privacy: .public)")
        // 送る前のものを使う。応答を待つ間に再読み込みすると、サーバーが紹介を消したあとの関係に替わる。
        let wasEndorsed = trustsCachedEndorsement ? cache[id]?.endorsed : nil
        let relationship: Relationship?
        do {
            relationship = try await api.send(change, id)
        } catch let error as RelationChangeAppliedError {
            logger.error("relation reload after change failed: \(SciaLog.describe(error.underlying), privacy: .public)")
            relationship = nil
        } catch {
            logger.error("relation change failed: \(SciaLog.describe(error), privacy: .public)")
            throw error
        }
        didApply(change, to: id, relationship: relationship, wasEndorsed: wasEndorsed)
        return relationship
    }

    private func didApply(_ change: UserRelationChange, to id: String, relationship: Relationship?, wasEndorsed: Bool?) {
        if let domain = change.domain {
            domainDidChange(domain, reloading: relationship == nil ? id : nil, besides: id)
            notify(.domainChanged(domain))
        }
        // ドメインの人の関係を忘れたあとに入れる。先に入れると、一緒に忘れる。
        if let relationship {
            cache[id] = relationship
        }
        if change.changesFollow || change.domain != nil {
            notify(.followChanged(id))
        }
        if let relationship {
            if change.changesHidden { statuses?.setAccount(relationship) }
            notify(.settled(relationship, byUser: true))
        }
        switch change {
        case .mute(let duration?):
            includeAfterMuteExpires(id, duration: duration)
        case .mute(nil), .unmute:
            // 前に決めた期限は、もう待たない。
            tasks.cancel(key: Self.muteExpiryKey(id))
        default:
            break
        }
        if change.changesEndorsements(wasEndorsed: wasEndorsed) {
            notify(.endorsementsChanged)
        }
    }

    /// `send(_:to:)`を通さずに変えた関係の応答（メモの保存、「リストに追加」の中のフォロー、プロフィールの編集での紹介など）を入れ、開いている画面に伝える。
    /// 直接送るのは、待っている変更があっても捨てたり待たせたりできない、書いた内容や続けて行う操作を伴うものだけにする。
    /// - Parameter changesFollow: フォローを変えた。フォロワー数も変わる。
    func receive(_ relationship: Relationship, changesFollow: Bool = false) {
        cache[relationship.id] = relationship
        if changesFollow {
            notify(.followChanged(relationship.id))
        }
    }

    /// 「ブロックしたドメイン」の画面で、`domain`をブロックしたか解除した。
    /// - Parameter blocks: ブロックした。サーバーはお互いのフォローを外し、紹介も消す。
    func domainDidChange(_ domain: String, blocks: Bool) {
        domainDidChange(domain)
        if blocks {
            notify(.endorsementsChanged)
        }
    }

    /// そのドメインの人と、見分けられない人の関係を忘れ、画面に出ている人の分をまとめて再読み込みする。
    /// 読めるまでは、画面は前の関係を出し続ける。フォローも外れるので、フォロワー数も再読み込みさせる。
    /// - Parameters:
    ///   - extra: 画面に出ていなくても再読み込みする人。
    ///   - changed: 変更を送った相手。関係は応答で入れるので、ここでは再読み込みも伝えることもしない。
    private func domainDidChange(_ domain: String, reloading extra: String? = nil, besides changed: String? = nil) {
        cache.forgetRelations(onDomain: domain, acct: acct)
        let shown = listeners.filter { $0.owner != nil }.flatMap { $0.shownIDs() }.filter { $0 != changed && RelationshipCache.mayBeOnDomain(domain, acct: acct($0)) }
        reload(shown + [extra].compactMap(\.self), purpose: .display)
        for id in Set(shown) {
            notify(.followChanged(id))
        }
    }

    private static func muteExpiryKey(_ id: String) -> String { "muteExpiry:\(id)" }

    /// 期間を決めたミュートは、期限が来たら関係を再読み込みし、ミュートが明けていれば、一覧から除くのをやめる。
    /// 再読み込みするのは、その間にブロックしたり、期間を選び直したりしていることがあるため。読めなければ、起動し直すまで除いたままにする。
    /// Mastodonは期限の時刻に予約したジョブ（`DeleteMuteWorker`）でミュートを消すため、ちょうどの時刻ではまだ残っていることがある。1分おいてから読む。
    private func includeAfterMuteExpires(_ id: String, duration: Duration) {
        guard statuses != nil else { return }
        tasks.run(key: Self.muteExpiryKey(id), .replacing, .display) { [weak self, clock] in
            do {
                try await clock.sleep(for: duration + .seconds(60))
                guard let self, let relationship = try await reloadRelationship(of: id), !relationship.muting else { return }
                self.statuses?.setAccount(relationship)
                notify(.settled(relationship, byUser: false))
            } catch is CancellationError {
                // 所有者が閉じたか、期限が来る前に、期間を選び直したかミュートを解除した。
            } catch {
                self?.logger.error("relationship reload after mute expired failed: \(SciaLog.describe(error), privacy: .public)")
            }
        }
    }
}
