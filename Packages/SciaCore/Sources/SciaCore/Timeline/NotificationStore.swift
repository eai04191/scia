public import Foundation

/// 通知を新しい順に保持する。RESTで取得したページと、ストリーミングで受信した通知を統合する。
///
/// サーバー側でグルーピングされた通知は、1グループを1件として保持し、同じグループは`groupKey`で1つにまとめる。
/// ストリーミングで受信した通知は、同じグループがローカルに存在すればそこへ追加して最上部へ移動する。
///
/// 切断中に読み切れないほど溜まった場合は、ホームと同様に、取得済み範囲とローカルデータの間にギャップを配置する（ローカルの通知を破棄すると、読み進めていた位置が失われるため）。
@MainActor
public final class NotificationStore {
    public typealias Fetch = @Sendable (TimelineQuery) async throws -> NotificationPage

    /// 新しい順。フィルターで非表示にする投稿に関する通知も含める（ページネーションの位置基準に使うため）。
    public private(set) var notifications: [MastodonNotification] = []
    /// デコード等に失敗した通知。新しい順。同じIDの通知が正常に取得できたら取り除く。
    public private(set) var unreadable: [UnreadableItem] = []
    /// これより古い通知はない。
    public private(set) var reachedEnd = false
    public private(set) var isLoading = false
    /// ストリーミングで受信し、まだタイムラインへ挿入していない通知（受信順）。
    public private(set) var pending: [MastodonNotification] = []
    /// 見た中で最も新しい通知のID。これより新しい通知を未読として数える。
    public private(set) var lastReadID: String?
    /// サーバーのmarkerに保存されている既読位置。
    public private(set) var savedReadID: String?
    /// 読み込んだ通知の間で、まだ読み込んでいない区間。
    public private(set) var gaps: [TimelineGap] = []
    /// 読み込み中のギャップのID。
    public private(set) var loadingGapIDs: Set<String> = []
    /// 直近の読み込みに失敗したギャップとそのエラー内容。再読み込み開始時にクリアする。
    private var failedGaps: [String: ErrorPresentation] = [:]

    /// 削除された投稿のID。削除前に開始したページ取得や遅延配信された通知で、その投稿の通知を復活させないために保持する。
    private var deletedStatusIDs: Set<Status.ID> = []
    /// 通知を非表示にするミュート、またはブロックしたアカウントのID。対象ユーザーからの通知を除外し、以後届いても追加しない。
    private var excludedAccountIDs: Set<String> = []
    /// ミュートしたハッシュタグの`HashtagMute.matchingKey(for:)`の値。
    private var excludedTagKeys: Set<String> = []
    /// ユーザー操作でタイムラインから除外した通知のID（承認・却下したフォローリクエスト等）。サーバー側でも削除されるが、直前に開始したページ取得で復活させない。
    /// 同じ通知がそのページで読み取り不可だった場合も、エラー行として復活させない。
    private var removedNotificationIDs: Set<MastodonNotification.ID> = []
    /// ユーザーが削除したグループのキー、削除時点のグループ内最新通知ID、削除順番号（`removalCount`の値）。
    /// 削除より前に開始したページ取得の結果では、IDにかかわらずそのグループを復活させない（取得開始後に届いた通知もサーバーの削除で消えているため）。
    /// ストリーミングで削除後に届いた通知は、同じキーでも削除時点のIDより新しければ新しいグループとして追加する（サーバーは削除後の新着通知までは消さないため）。
    private var removedGroups: [String: (id: MastodonNotification.ID, order: Int)] = [:]
    /// グループを削除した累計回数。ページ取得開始時の値と比較し、そのレスポンスが削除前に開始したものかを判別する。
    private var removalCount = 0
    /// ストリーミングで受信してグループへ追加した通知（グループキーごとの受信順）。
    /// 補完レスポンスの待機中に新着を追加すると、ローカルのグループがレスポンスより新しくなる。レスポンス側の人数には未受信分が含まれるため、ローカル側を残すとその分が欠落する。
    /// レスポンスの値に対して、レスポンスより後に届いた分を再適用するために使う。レスポンスがそれより新しくなったら破棄する。
    private var streamedArrivals: [String: [MastodonNotification]] = [:]
    /// 補完を開始したがまだ成功していない基準ID。失敗後に新着が挿入されて最新IDが進んでも、次回の補完はここから取得する。
    private var unfilledSinceID: String?
    private var isFilling = false
    /// 補完の実行中に再度補完が要求されたときの基準ID。現在の補完完了後に、ここから続けて取得する。
    private var refillSinceID: String?
    private let pageSize: Int
    private let filtering: StatusFiltering?
    private let fetch: Fetch
    private let now: @MainActor () -> Date

    /// - Parameter filtering: 通知内の投稿に適用するサーバーのフィルター。nilなら適用しない。
    /// - Parameter now: フィルターの有効期限と比較する現在日時。
    public init(pageSize: Int, filtering: StatusFiltering? = nil, now: @escaping @MainActor () -> Date = SystemTime.now, fetch: @escaping Fetch) {
        self.now = now
        self.pageSize = pageSize
        self.filtering = filtering
        self.fetch = fetch
    }

    /// 通知タイムラインに表示する通知、読み取り不可項目、およびギャップの一覧（新しい順）。フィルターで非表示にする投稿の通知は含まない。
    /// ギャップは、新しい側の端と同じIDを持つ通知の直下に配置する。
    public var entries: [TimelineEntry] {
        let now = now()
        let items = notifications.filter { !isFilteredOut($0, now: now) }.map { ($0.id, false, TimelineEntry.notification($0)) }
            + unreadable.map { ($0.id, false, TimelineEntry.unreadable($0)) }
            + gaps.map { ($0.newerID, true, TimelineEntry.gap($0)) }
        return items
            .sorted { $0.0 == $1.0 ? !$0.1 && $1.1 : StatusID.isNewer($0.0, than: $1.0) }
            .map(\.2)
    }

    /// 直近の読み込みに失敗したギャップとエラー内容。ギャップ行内に失敗理由を表示するために使う。閉じたギャップは含めない。
    public var gapFailures: [String: ErrorPresentation] {
        let ids = Set(gaps.map(\.id))
        return failedGaps.filter { ids.contains($0.key) }
    }

    /// 取得済み通知も読み取り不可通知も存在しない状態。読み取り不可通知のみの場合でも続きを読み込めるため空とはみなさない。
    public var isEmpty: Bool { notifications.isEmpty && unreadable.isEmpty }

    /// 取得済み通知と読み取り不可通知のID一覧（新しい順）。ページネーションの基準位置に使う。
    /// 読み取り不可通知も含めるのは、1ページ全体がデコード失敗した場合でも先へ進めるようにするため。
    /// グループについては取得範囲内の最古の通知IDも含める（続きはグループ内の最古の通知より古い側から取得するため）。
    private var itemIDs: [String] {
        (notifications.flatMap { [$0.id, $0.pageMinID] } + unreadable.flatMap { [$0.id] + ($0.pageMinID.map { [$0] } ?? []) })
            .sorted { StatusID.isNewer($0, than: $1) }
    }

    /// 最新ページで内容を置き換える。読み込み中の場合は何もせずnilを返す。`markerID`を指定すると既読位置に設定する。
    public func loadInitial(markerID: String? = nil) async throws -> [MastodonNotification]? {
        guard !isLoading else { return nil }
        isLoading = true
        defer { isLoading = false }

        let removals = removalCount
        try await replace(with: try await fetch(TimelineQuery(limit: pageSize)), fetchedAfter: removals)
        if let markerID {
            applySavedMarker(markerID)
        }
        return notifications
    }

    /// 最新のページを読み、手元の行のうち、そのページより後ろにあるものを残してつなぐ（`HeadPageJoin`）。読み込み中の場合は何もしない。
    /// 通知をグループにまとめない一覧で使う。グループは新しい通知が届くと前へ動くので、行のIDでは、続けて読めたかを比べられない。
    func loadNewestPage(isAtTop: () -> Bool) async throws -> NewestChange {
        guard !isLoading else { return .none }
        isLoading = true
        defer { isLoading = false }

        let removals = removalCount
        let page = try await fetch(TimelineQuery(limit: pageSize))
        let ids = (notifications.map(\.id) + unreadable.map(\.id)).sorted { StatusID.isNewer($0, than: $1) }
        switch HeadPageJoin.of(page.ids, before: ids, isAtTop: isAtTop) {
        case .following(let start):
            let following = Set(ids[start...])
            notifications.removeAll { !following.contains($0.id) }
            unreadable.removeAll { !following.contains($0.id) }
            _ = merge(page, fetchedAfter: removals)
        case .replacing:
            try await replace(with: page, fetchedAfter: removals)
            return .replaced
        case .keeping:
            break
        }
        return .merged
    }

    /// - Parameter removals: `page`の取得を始めたときの`removalCount`。
    private func replace(with page: NotificationPage, fetchedAfter removals: Int) async throws {
        notifications = Self.sorted(page.notifications.compactMap { admitted($0, fetchedAfter: removals) })
        unreadable = Self.sorted(page.unreadable.filter { !removedNotificationIDs.contains($0.id) }, excluding: notifications)
        gaps = []
        reachedEnd = page.isEmpty
        // 取得した通知がすべてフィルターで非表示になり行が0件になると、次ページを読み込む契機が失われるため、表示可能な通知が出るまで古いページを読み進める。
        // 追加読み込みに失敗した場合は空の状態に戻す。非表示の通知だけが残ると空でない扱いになり、再読み込み時に初回読み込みからやり直せなくなるため。
        if entries.isEmpty, !reachedEnd, let oldestID = itemIDs.last {
            do {
                _ = try await fetchOlder(than: oldestID)
            } catch {
                notifications = []
                unreadable = []
                reachedEnd = false
                throw error
            }
        }
    }

    /// 末尾より古いページを読み、新たに足した通知を返す。
    /// 読み込み中、終端に達している、まだ1件もない場合は何もせずnilを返す。
    public func loadOlder() async throws -> [MastodonNotification]? {
        guard !isLoading, !reachedEnd, let oldestID = itemIDs.last else { return nil }
        isLoading = true
        defer { isLoading = false }

        return try await fetchOlder(than: oldestID)
    }

    /// `oldestID`より古いページを読み込み、追加された通知のうちタイムラインに表示されるものを返す。
    /// 取得した通知がすべてフィルターで非表示になった場合は、表示可能な通知または読み取り不可通知が出るか、終端に達するまで読み続ける
    /// （末尾の行が表示されることが次ページ読み込みのトリガーであるため、行が増えないと読み込みが止まってしまう）。
    private func fetchOlder(than oldestID: String) async throws -> [MastodonNotification] {
        var maxID = oldestID
        while true {
            let removals = removalCount
            let page = try await fetch(TimelineQuery(maxID: maxID, limit: pageSize))
            let rowCount = entries.count
            let added = merge(page, fetchedAfter: removals)
            guard added.isEmpty, entries.count == rowCount else { return added }
            // 削除済み投稿の通知やミュート・ブロック対象からの通知のみだった場合はタイムラインに残らないため、そのページ最古の通知の先へ進む。
            // 0件が返るか、`max_id`によらず同じページを返すサーバーで位置が進まなければ、終端とみなす。終端にしないと、末尾に近づくたびに同じページを読み込む。
            guard let next = page.ids.reduce(itemIDs.last, { oldest, id in oldest.map { Self.older($0, id) } ?? id }), !page.isEmpty, StatusID.isNewer(maxID, than: next) else {
                reachedEnd = true
                return added
            }
            maxID = next
        }
    }

    /// ストリーミング切断中の通知を読み込み、新たに追加された通知を新しい順に返す。補完中の場合はnilを返す。
    ///
    /// ローカルの最新通知より新しい範囲を、最新側からローカルと繋がるまで最大`maxPages`ページ読み込む。
    /// 繋がらなかった場合は、取得した最古の通知とローカルの最新通知の間にギャップを配置し、`loadGap(_:from:)`で取得できるようにする。
    ///
    /// 失敗時は何も反映せず、次回も同一の基準位置から読み込む。補完中に呼ばれた場合は
    /// その時点の基準を保持し、現在の補完完了後に続けて読み込む。継続時は、現在の補完で取得済みの範囲より新しい箇所から読み込む
    /// （取得済み範囲を再読み込みすると、繋がらなかった場合に同じ範囲へ重複したギャップができるため）。
    ///
    /// - Parameter progress: 1ページ読み込むごとに、この補完で取得した通知件数を渡す（ローカルの通知と重複する分も含める）。
    ///   新規追加分はローカルと繋がったか判明するまで確定しないため。補完中の呼び出しでnilを返す場合は呼ばれない。
    public func fillFromLatest(maxPages: Int, progress: ((Int) -> Void)? = nil) async throws -> [MastodonNotification]? {
        guard !isFilling else {
            if let newest = newestFillBaseID {
                refillSinceID = refillSinceID.map { Self.older($0, newest) } ?? newest
            }
            return nil
        }
        isFilling = true
        defer { isFilling = false }

        var added: [MastodonNotification] = []
        var readCount = 0
        var next = unfilledSinceID ?? newestFillBaseID
        repeat {
            let sinceID = next
            unfilledSinceID = sinceID
            let fetched: NotificationPage
            let isConnected: Bool
            let readBefore = readCount
            let removals = removalCount
            do {
                (fetched, isConnected) = try await fetchNewer(than: sinceID, maxPages: maxPages) { count in
                    readCount = readBefore + count
                    progress?(readCount)
                }
            } catch {
                if let sinceID, let refillSinceID {
                    unfilledSinceID = Self.older(sinceID, refillSinceID)
                    self.refillSinceID = nil
                }
                throw error
            }
            unfilledSinceID = nil
            if sinceID == nil {
                // 0件の状態から読み込んだ最新ページに通知が含まれていれば、さらに古い通知が存在する可能性がある。
                // ページ件数が上限に達しているかでは判断しない（指定上限より少なく返すサーバーがあるため）。
                reachedEnd = fetched.isEmpty
            }
            added += merge(fetched, fetchedAfter: removals)
            if !isConnected, let sinceID, let oldestFetched = fetched.ids.min(by: { StatusID.isNewer($1, than: $0) }), StatusID.isNewer(oldestFetched, than: sinceID) {
                gaps.append(TimelineGap(newerID: oldestFetched, olderID: sinceID))
            }
            let newestFetched = fetched.ids.max { StatusID.isNewer($1, than: $0) } ?? sinceID
            next = refillSinceID.map { refillSinceID in newestFetched.map { Self.newer(refillSinceID, $0) } ?? refillSinceID }
            refillSinceID = nil
        } while next != nil
        return Self.sorted(added)
    }

    /// `sinceID`より新しい通知を、最新側から最大`maxPages`ページ読み込む。0件が返ればローカルと繋がったとみなす。
    /// `sinceID`がnilの場合はローカルに通知が存在しないため、最新1ページのみ取得して繋がったものとする。
    ///
    /// 上限未満のページ件数だけでは繋がったと判断しない（指定上限より少なく返すサーバーでは、その下にも通知が残っているため）。
    /// 上限ページ数に達した時点でそのページが上限未満だった場合は、0件か確認するために1回だけ追加で読み込む。
    /// - Parameter progress: 1ページ読み込むごとに、ここまでで取得した通知件数を渡す。
    private func fetchNewer(than sinceID: String?, maxPages: Int, progress: (Int) -> Void) async throws -> (NotificationPage, isConnected: Bool) {
        guard let sinceID else {
            let page = try await fetch(TimelineQuery(limit: pageSize))
            progress(page.count)
            return (page, true)
        }
        var fetched = NotificationPage(notifications: [])
        var maxID: String?
        var remainingPages = max(maxPages, 1)
        var canConfirm = true
        while true {
            let page = try await fetch(TimelineQuery(maxID: maxID, sinceID: sinceID, limit: pageSize))
            guard let oldest = page.ids.min(by: { StatusID.isNewer($1, than: $0) }) else {
                return (fetched, true)
            }
            fetched = NotificationPage(notifications: fetched.notifications + page.notifications, unreadable: fetched.unreadable + page.unreadable)
            progress(fetched.count)
            maxID = oldest
            remainingPages -= 1
            guard remainingPages == 0 else { continue }
            guard page.count < pageSize, canConfirm else {
                return (fetched, false)
            }
            canConfirm = false
            remainingPages = 1
        }
    }

    // MARK: - ギャップ

    /// ギャップを読み込み、新たに追加された通知を新しい順に返す。読み切れなかった分はギャップとして残す。
    /// 対象のギャップが存在しない、または読み込み中の場合は何もせずnilを返す。
    ///
    /// ホームと同様に、ギャップを閉じるのは0件が返ったときのみとする（指定上限より少なく返すサーバーでは、上限未満のページの先にも通知が残っているため）。
    /// 取得件数が上限未満の場合はその場で1回だけ追加読み込みを行い、0件ならギャップを閉じる。
    public func loadGap(_ id: String, from direction: TimelineStore.GapDirection) async throws -> [MastodonNotification]? {
        guard gaps.contains(where: { $0.id == id }), !loadingGapIDs.contains(id) else { return nil }
        loadingGapIDs.insert(id)
        failedGaps[id] = nil
        defer { loadingGapIDs.remove(id) }

        var added: [MastodonNotification] = []
        for attempt in 0..<2 {
            guard let gap = gaps.first(where: { $0.id == id }) else { break }
            let removals = removalCount
            let page: NotificationPage
            do {
                page = try await fetch(Self.query(for: gap, from: direction, limit: pageSize))
            } catch {
                // キャンセルはエラーではないため、ギャップの失敗状態として記録しない。
                if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                    failedGaps[id] = ErrorPresentation(error)
                }
                // 確認用の2回目が失敗しても、1回目で取得した分は反映済みのため、ギャップを残してそのまま返す。
                guard attempt > 0 else { throw error }
                break
            }
            added += merge(page, fetchedAfter: removals)
            guard shrink(id, by: page, from: direction), page.count < pageSize else { break }
        }
        return Self.sorted(added)
    }

    private static func query(for gap: TimelineGap, from direction: TimelineStore.GapDirection, limit: Int) -> TimelineQuery {
        switch direction {
        case .fromNewer: TimelineQuery(maxID: gap.newerID, sinceID: gap.olderID, limit: limit)
        case .fromOlder: TimelineQuery(maxID: gap.newerID, minID: gap.olderID, limit: limit)
        }
    }

    /// 読み込んだページの分だけギャップの範囲を狭める。0件なら閉じ、ギャップが残っていればtrueを返す。
    private func shrink(_ id: String, by page: NotificationPage, from direction: TimelineStore.GapDirection) -> Bool {
        guard let index = gaps.firstIndex(where: { $0.id == id }) else { return false }
        let ids = page.ids
        let edge = switch direction {
        case .fromNewer: ids.min { StatusID.isNewer($1, than: $0) }
        case .fromOlder: ids.max { StatusID.isNewer($1, than: $0) }
        }
        let gap = gaps[index]
        // 取得した通知が区間の端に到達したら、その区間内には未取得の通知が残っていない。
        guard let edge, StatusID.isNewer(gap.newerID, than: edge), StatusID.isNewer(edge, than: gap.olderID) else {
            gaps.remove(at: index)
            return false
        }
        gaps[index] = switch direction {
        case .fromNewer: gap.narrowed(newerID: edge)
        case .fromOlder: gap.narrowed(olderID: edge)
        }
        return true
    }

    // MARK: - ストリーミング

    /// 受信した通知を保留キューに溜める。空の状態で最初の1件を受け取ったらtrueを返し、バッチ挿入タイマー開始のトリガーとする。
    /// フィルターで非表示にする投稿の通知は溜めない（挿入してもタイムラインに表示されないため）。
    public func receive(_ notification: MastodonNotification) -> Bool {
        guard !isDiscarded(notification), !isFilteredOut(notification, now: now()), !notifications.contains(where: { $0.id == notification.id }), !pending.contains(where: { $0.id == notification.id }) else {
            return false
        }
        pending.append(notification)
        return pending.count == 1
    }

    /// 保留していた通知をID順でマージし、新たに追加されたか最上部へ移動した通知を新しい順に返す。
    ///
    /// グルーピング対象の通知は、同じグループがローカルにあればそこへ追加して最上部へ移動する。すでにそのグループに含まれているユーザーの通知は追加も移動もしない。
    /// 読み込み済みの末尾より古い通知は破棄する（末尾に追加すると、次の古いページを読む際の`max_id`がずれて間の通知を読み飛ばすため）。
    /// 読み取り不可通知と同じIDの通知は、末尾にあっても置き換える（並び順が変わらないため）。
    public func flushPending() -> [MastodonNotification] {
        defer { pending.removeAll() }
        var arrivals = pending.sorted { StatusID.isNewer($1.id, than: $0.id) }
        if !reachedEnd, let oldestID = itemIDs.last {
            let unreadableIDs = Set(unreadable.map(\.id))
            arrivals = arrivals.filter { StatusID.isNewer($0.id, than: oldestID) || unreadableIDs.contains($0.id) }
        }
        var current = Dictionary(notifications.map { ($0.groupKey, $0) }, uniquingKeysWith: { first, _ in first })
        let knownIDs = Set(notifications.map(\.id))
        var changed: [String: MastodonNotification] = [:]
        for arrival in arrivals.compactMap({ admitted($0) }) where !knownIDs.contains(arrival.id) {
            if let existing = current[arrival.groupKey] {
                // グループ内の最新通知より古い通知は、補完で取得したグループにすでに含まれている。
                guard StatusID.isNewer(arrival.id, than: existing.id), let grown = existing.adding(arrival) else { continue }
                current[arrival.groupKey] = grown
                changed[arrival.groupKey] = grown
            } else {
                current[arrival.groupKey] = arrival
                changed[arrival.groupKey] = arrival
            }
            if arrival.type.isGrouped {
                streamedArrivals[arrival.groupKey, default: []].append(arrival)
            }
        }
        notifications = Self.sorted(Array(current.values))
        unreadable = Self.sorted(unreadable, excluding: notifications)
        // タイムラインから除外されたグループの分は、再適用先がないため破棄する。
        streamedArrivals = streamedArrivals.filter { current[$0.key] != nil }
        return Self.sorted(Array(changed.values)).filter { !isFilteredOut($0, now: now()) }
    }

    /// 通知に含まれる投稿を`transform`で更新する（お気に入り等の操作結果を反映）。表示に関わる変化があればtrueを返す。
    @discardableResult
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) -> Bool {
        pending = pending.map { Self.updating(id, in: $0, transform) }
        let replaced = notifications.map { Self.updating(id, in: $0, transform) }
        guard replaced != notifications else { return false }
        notifications = replaced
        return true
    }

    /// 削除された投稿に関する通知を除外する（サーバー側でも投稿削除時にお気に入り等の関連通知が削除される）。表示に関わる変化があればtrueを返す。
    @discardableResult
    public func removeStatus(_ id: Status.ID) -> Bool {
        deletedStatusIDs.insert(id)
        return readmit()
    }

    /// ミュートしたハッシュタグ付きの投稿の通知を非表示にし、以後届いても表示しない。表示に関わる変化があればtrueを返す。
    /// ミュート前に開始した読み込みのレスポンスにはサーバーのフィルター結果が付いていないため、非表示対象のタグをローカルで保持しておく。
    /// 破棄せずフィルター非表示の通知と同様に内部に保持し、ページネーションの位置基準には含める（1ページ全体がそのタグの通知でも次のページを読めるようにするため）。
    @discardableResult
    public func excludeTag(_ name: String) -> Bool {
        let before = entries
        excludedTagKeys.insert(HashtagMute.matchingKey(for: name))
        return entries != before
    }

    /// ミュート解除または期限切れになったハッシュタグ付き投稿の通知を再表示する。内部に保持していた通知は即座に復帰する。
    public func includeTag(_ name: String) {
        excludedTagKeys.remove(HashtagMute.matchingKey(for: name))
    }

    /// 通知を非表示にするミュート、またはブロックした相手からの通知を除外し、以後届いても追加しない。表示に関わる変化があればtrueを返す。
    /// グループからはそのアカウントのみを外し、他のアカウントが残る場合はグループ自体を残す。
    @discardableResult
    public func excludeAccount(_ id: String) -> Bool {
        excludedAccountIDs.insert(id)
        return readmit()
    }

    /// 保留中および保持中の通知に除外ルールを再適用する。表示に関わる変化があればtrueを返す。
    private func readmit() -> Bool {
        pending.removeAll(where: isDiscarded)
        let remaining = notifications.compactMap { admitted($0) }
        guard remaining != notifications else { return false }
        notifications = remaining
        return true
    }

    /// ミュートやブロックを解除した相手からの通知を再び受け入れるようにする。除外済みの通知は自動復元せず、再読み込み時に復元される。
    public func includeAccount(_ id: String) {
        excludedAccountIDs.remove(id)
    }

    /// 承認または却下したフォローリクエストの通知と、同じユーザーからの他のフォローリクエスト通知を除外する。表示に関わる変化があればtrueを返す。
    /// 処理済みの通知は、レスポンス待機中に補完等でタイムラインから外れていても、IDを記録して再出現を防ぐ。
    @discardableResult
    public func removeFollowRequests(answering request: MastodonNotification) -> Bool {
        let isResolved = { (notification: MastodonNotification) in notification.type == .followRequest && notification.account.id == request.account.id }
        removedNotificationIDs.insert(request.id)
        removedNotificationIDs.formUnion((notifications + pending).filter(isResolved).map(\.id))
        pending.removeAll(where: isResolved)
        let remaining = notifications.filter { !isResolved($0) }
        guard remaining.count != notifications.count else { return false }
        notifications = remaining
        return true
    }

    /// ユーザーが削除した通知を除外する。表示に関わる変化があればtrueを返す。
    /// 削除した通知は、レスポンス待機中に補完でタイムラインから外れていても、IDを記録して再出現を防ぐ。
    /// レスポンス待機中に読み込んだページで、同じ通知が読み取り不可行として含まれていた場合も除外する。
    /// - Parameter groupKey: 削除したグループのキー。メニューを開いてからレスポンスが届くまでに新着が追加されてグループIDが変わっていても、このキーで除外する。
    @discardableResult
    public func removeNotification(_ id: MastodonNotification.ID, groupKey: String? = nil) -> Bool {
        removedNotificationIDs.insert(id)
        let key = groupKey ?? notifications.first(where: { $0.id == id })?.groupKey
        if let key {
            let newestID = notifications.first { $0.groupKey == key }.map { StatusID.isNewer($0.id, than: id) ? $0.id : id } ?? id
            removalCount += 1
            removedGroups[key] = (newestID, removalCount)
        }
        pending.removeAll { $0.id == id || ($0.groupKey == key && key != nil) }
        if let key {
            streamedArrivals[key] = nil
        }
        let remaining = notifications.filter { $0.id != id && $0.groupKey != key }
        let remainingUnreadable = unreadable.filter { $0.id != id }
        guard remaining.count != notifications.count || remainingUnreadable.count != unreadable.count else { return false }
        notifications = remaining
        unreadable = remainingUnreadable
        return true
    }

    private static func updating(_ id: Status.ID, in notification: MastodonNotification, _ transform: (Status) -> Status) -> MastodonNotification {
        guard let status = notification.status else { return notification }
        let replaced = TimelineStore.updating(id, in: status, transform)
        guard replaced != status else { return notification }
        return notification.replacing(status: replaced)
    }

    // MARK: - 未読

    /// 画面に表示された通知を既読にする。既読の位置は新しい方へだけ進む。
    public func markRead(_ ids: some Sequence<String>) {
        let ids = Array(ids)
        lastReadID = Self.advanced(lastReadID, to: ids)
        #if DEBUG
        lastSavableReadID = Self.advanced(lastSavableReadID, to: ids.filter { !debugLocalOnlyIDs.contains($0) })
        #endif
    }

    private static func advanced(_ current: String?, to ids: [String]) -> String? {
        guard let newest = ids.max(by: { StatusID.isNewer($1, than: $0) }) else { return current }
        if let current, !StatusID.isNewer(newest, than: current) { return current }
        return newest
    }

    /// サーバーに保存された既読位置を取り込む。他の端末で読み進めていれば、未読がその分減る。
    public func applySavedMarker(_ id: String) {
        markRead([id])
        markSaved(id)
    }

    #if DEBUG
    /// サーバーに存在しないデバッグ用通知のID。閲覧するとローカルでは既読になるが、サーバーに保存する既読位置や補完の基準には使わない。
    /// デバッグ用通知のIDはローカルの最新IDより大きく生成するため、保存してしまうと実際の通知が追い越すまで未読数をカウントできず、
    /// 補完の基準にすると切断中に届いた実際の通知を読み落とすことになる。
    public var debugLocalOnlyIDs: Set<String> = []
    /// サーバーに保存可能な通知のうち、閲覧済みの最新ID。
    private var lastSavableReadID: String?
    #endif

    /// 補完の基準にする、ローカルで最も新しい通知のID。
    private var newestFillBaseID: String? {
        #if DEBUG
        itemIDs.first { !debugLocalOnlyIDs.contains($0) }
        #else
        itemIDs.first
        #endif
    }

    /// サーバーへ保存すべき既読位置。保存済みより進んでいなければnil。
    public var readIDToSave: String? {
        #if DEBUG
        let candidate = lastSavableReadID
        #else
        let candidate = lastReadID
        #endif
        guard let candidate else { return nil }
        if let savedReadID, !StatusID.isNewer(candidate, than: savedReadID) { return nil }
        return candidate
    }

    /// 既読位置をサーバーに保存済みとして記録する。保存済み位置は新しい方へだけ進む。
    public func markSaved(_ id: String) {
        if let savedReadID, !StatusID.isNewer(id, than: savedReadID) { return }
        savedReadID = id
    }

    /// 既読位置より新しい読み込み済み通知の件数。既読位置が未定なら0。フィルターで非表示の通知は数えない。
    public var unreadCount: Int {
        guard let lastReadID else { return 0 }
        let now = now()
        return notifications.prefix { StatusID.isNewer($0.id, than: lastReadID) }.count { !isFilteredOut($0, now: now) }
    }

    /// 既読位置より新しい通知が末尾の先またはギャップ内に未取得のまま残っており、実際の未読数が`unreadCount`より多い可能性があるかどうか。
    public var hasUnloadedUnread: Bool {
        guard let lastReadID else { return false }
        if gaps.contains(where: { StatusID.isNewer($0.newerID, than: lastReadID) }) { return true }
        guard !reachedEnd, let oldestID = itemIDs.last else { return false }
        return StatusID.isNewer(oldestID, than: lastReadID)
    }

    // MARK: - 並べ替え

    /// 削除された投稿に関する通知、処理済みフォローリクエスト、削除済み通知、または除外対象アカウントのみの通知かどうか。
    private func isDiscarded(_ notification: MastodonNotification) -> Bool {
        admitted(notification) == nil
    }

    /// タイムラインに格納可能な形へ変換する。除外対象ならnil。グループからは除外対象アカウントのみを外す。
    /// - Parameter removals: ページ取得由来の通知なら、ページ取得開始時の`removalCount`。それ以降に削除されたグループは、IDにかかわらず復活させない。
    private func admitted(_ notification: MastodonNotification, fetchedAfter removals: Int? = nil) -> MastodonNotification? {
        guard !removedNotificationIDs.contains(notification.id), !isAboutDeletedStatus(notification) else { return nil }
        if let removed = removedGroups[notification.groupKey] {
            if let removals, removed.order > removals { return nil }
            if !StatusID.isNewer(notification.id, than: removed.id) { return nil }
        }
        return notification.removingAccounts(excludedAccountIDs)
    }

    /// ミュートしたハッシュタグ付きの投稿の通知かどうか。自分の投稿はサーバーのフィルターと同様に除外しない（docs/filters.md）。
    private func hasExcludedTag(_ notification: MastodonNotification) -> Bool {
        guard let status = notification.status, !excludedTagKeys.isEmpty, status.displayed.account.id != filtering?.myAccountID else { return false }
        return excludedTagKeys.contains { status.hasTag(matching: $0) }
    }

    private func isAboutDeletedStatus(_ notification: MastodonNotification) -> Bool {
        guard let status = notification.status else { return false }
        return deletedStatusIDs.contains(status.id) || status.reblog.map { deletedStatusIDs.contains($0.id) } ?? false
    }

    /// 未登録の通知と読み取り不可通知を追加し、追加された通知のうちタイムラインに表示されるものを新しい順に返す。読み取り不可通知と同IDの通知は置き換える。
    /// ローカルと同じグループは最新通知IDが新しいほうを採用し、更新されたものを追加分として返す
    /// （サーバーは取得範囲の上限より古い同グループ通知もすべて集計して返すため、新しいほうが古いほうを包含する）。
    /// - Parameter removals: ページ読み込み開始時の`removalCount`。
    private func merge(_ page: NotificationPage, fetchedAfter removals: Int) -> [MastodonNotification] {
        let known = Dictionary(notifications.map { ($0.groupKey, $0.id) }, uniquingKeysWith: { first, _ in first })
        let (incoming, replayedKeys) = replayingArrivals(onto: page.notifications.compactMap { admitted($0, fetchedAfter: removals) })
        let added = Self.sorted(incoming.filter { notification in known[notification.groupKey].map { StatusID.isNewer(notification.id, than: $0) } ?? true })
        // 同じIDならローカル側を残す。操作結果を反映したローカルの投稿状態が、読み込み開始時点の古いレスポンスで上書きされるのを防ぐため。
        notifications = Self.sorted(incoming + notifications.filter { !replayedKeys.contains($0.groupKey) })
        let knownIDs = Set(itemIDs)
        unreadable = Self.sorted(unreadable + page.unreadable.filter { !knownIDs.contains($0.id) && !removedNotificationIDs.contains($0.id) }, excluding: notifications)
        return added.filter { !isFilteredOut($0, now: now()) }
    }

    /// ページで取得したグループのうち、ローカルのほうが新しいもの（レスポンス待機中にストリーミングで新着を追加したグループ）に対し、レスポンス時点より後に届いた通知を再適用する。
    /// 再適用したグループはローカルの行位置（最新通知ID）と投稿状態を引き継ぐため、行は移動しない。再適用したグループのキー集合も返す。
    /// レスポンスより新しい通知がローカルに届いていないキーは、保持不要のため破棄する。
    private func replayingArrivals(onto incoming: [MastodonNotification]) -> ([MastodonNotification], Set<String>) {
        let local = Dictionary(notifications.map { ($0.groupKey, $0) }, uniquingKeysWith: { first, _ in first })
        var replayedKeys: Set<String> = []
        let result = incoming.map { snapshot -> MastodonNotification in
            let later = streamedArrivals[snapshot.groupKey]?.filter { StatusID.isNewer($0.id, than: snapshot.id) } ?? []
            streamedArrivals[snapshot.groupKey] = later.isEmpty ? nil : later
            guard let current = local[snapshot.groupKey], StatusID.isNewer(current.id, than: snapshot.id), !later.isEmpty else { return snapshot }
            replayedKeys.insert(snapshot.groupKey)
            let grown = later.reduce(snapshot) { $0.adding($1) ?? $0 }
            let page = StatusID.isNewer(grown.pageMinID, than: current.pageMinID) ? current.pageMinID : grown.pageMinID
            return MastodonNotification(
                id: current.id, type: grown.type, createdAt: current.createdAt, account: grown.account, status: current.status, groupKey: grown.groupKey,
                notificationsCount: grown.notificationsCount, sampleAccounts: grown.sampleAccounts, pageMinID: page, reactionEmoji: grown.reactionEmoji
            )
        }
        return (result, replayedKeys)
    }

    /// 投稿がフィルターの「隠す」に一致した、またはミュートしたハッシュタグ付きの投稿に関する通知かどうか。
    private func isFilteredOut(_ notification: MastodonNotification, now: Date) -> Bool {
        if hasExcludedTag(notification) { return true }
        guard let filtering, let status = notification.status else { return false }
        return filtering.verdict(for: status, now: now).isHidden
    }

    /// IDの新しい順に並べ、同一グループを1つにまとめる。最新通知IDが新しいほうを残し、同じ場合は後者を残す。
    /// ページネーションの基準位置（`pageMinID`）は、より古いほうを採用する。
    private static func sorted(_ notifications: [MastodonNotification]) -> [MastodonNotification] {
        Dictionary(notifications.map { ($0.groupKey, $0) }, uniquingKeysWith: { old, new in
            StatusID.isNewer(old.id, than: new.id) ? old.extendingPage(to: new.pageMinID) : new.extendingPage(to: old.pageMinID)
        })
        .values
        .sorted { StatusID.isNewer($0.id, than: $1.id) }
    }

    /// IDの新しい順に並べ、同一IDを1つにまとめる。同じIDの通知が正常に取得できていれば除外する。
    private static func sorted(_ items: [UnreadableItem], excluding notifications: [MastodonNotification]) -> [UnreadableItem] {
        let readIDs = Set(notifications.map(\.id))
        return Dictionary(items.filter { !readIDs.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
            .values
            .sorted { StatusID.isNewer($0.id, than: $1.id) }
    }

    private static func older(_ lhs: String, _ rhs: String) -> String {
        StatusID.isNewer(lhs, than: rhs) ? rhs : lhs
    }

    private static func newer(_ lhs: String, _ rhs: String) -> String {
        StatusID.isNewer(lhs, than: rhs) ? lhs : rhs
    }
}
