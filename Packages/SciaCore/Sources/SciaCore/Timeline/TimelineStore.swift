public import Foundation
import os

/// タイムラインの投稿を新しい順に保持する。RESTで取得したページと、ストリーミングで受信したイベントを統合する。
///
/// 投稿はID順に並べる。RESTのページネーションがID境界で取得するため、表示順もIDに揃えておくことで境界での読み飛ばしや重複を防ぐ。
/// ただし、ストリーミングで受信した投稿のうちタイムライン上の最新投稿よりIDが古いものは、受信順に最上部へ挿入する。
/// 他サーバーの投稿は送信元が申告する日時を元にIDが付与されるため、配送が遅延した投稿をID順で挿入すると既読行の間に入って見落とすためである。
/// 補完や古いページ読み込みの境界は、表示順ではなくIDで決定する。
@MainActor
public final class TimelineStore {
    public typealias Fetch = @Sendable (TimelineQuery) async throws -> TimelinePage

    /// 全状態。テストで変更前後を丸ごと比較できるよう1つの値型にまとめている。`State`を参照。
    private(set) var state = State()

    /// 新しい順。
    public var entries: [TimelineEntry] { state.entries }
    /// これより古い投稿はない。
    public var reachedEnd: Bool { state.reachedEnd }
    public var isLoading: Bool { state.isLoading }
    /// 直近の読み込みで、サーバーがホームを再生成中だった。結果が揃っていないため、時間をおいて再読み込みする。
    public var isRegenerating: Bool { state.isRegenerating }
    /// ストリーミングで受信し、まだ挿入していない投稿（受信順）。
    public var pending: [Status] { state.pending }
    /// 見た中で最も新しい投稿のID。サーバーに保存する既読位置に使う。
    public var lastReadID: String? { state.lastReadID }
    /// サーバーのmarkerに保存されている既読位置。
    public var savedReadID: String? { state.savedReadID }
    /// 読み込み中のギャップのID。
    public var loadingGapIDs: Set<String> { state.loadingGapIDs }
    private let pageSize: Int
    /// 初回読み込みで最新ページを取得する件数。
    private let initialPageSize: Int
    private let filtering: StatusFiltering?
    private let now: @MainActor () -> Date
    private let fetch: Fetch
    private let logger = SciaLog.logger(category: "timeline")

    /// - Parameters:
    ///   - pageSize: 1回に読み込む件数。
    ///   - initialPageSize: 初回読み込みで最新ページを取得する件数。nilなら`pageSize`。既読位置の前後およびその後の読み込みは`pageSize`を使う。
    ///   - filtering: このタイムラインに適用するサーバーのフィルター。nilなら適用しない。
    ///   - now: 現在時刻を返すクロージャ。フィルターの有効期限切れ判定に使う。
    public init(pageSize: Int, initialPageSize: Int? = nil, filtering: StatusFiltering? = nil, now: @escaping @MainActor () -> Date = SystemTime.now, fetch: @escaping Fetch) {
        self.pageSize = pageSize
        self.initialPageSize = initialPageSize ?? pageSize
        self.filtering = filtering
        self.now = now
        self.fetch = fetch
    }

    /// タイムラインに表示する投稿（新しい順）。フィルターで非表示にする投稿は含まない。
    public var statuses: [Status] { state.entries.compactMap(\.status) }

    /// フィルターで非表示にする投稿も含めた、読み込み済みの投稿一覧。
    private var allStatuses: [Status] { statuses + state.hiddenStatuses }

    private var loadedIDs: Set<String> {
        if let cached = state.derived.loadedIDs { return cached }
        var ids = Set(state.entries.lazy.compactMap(\.status?.id))
        ids.formUnion(state.hiddenStatuses.lazy.map(\.id))
        state.derived.loadedIDs = ids
        return ids
    }

    /// 取得済み投稿も読み取り不可投稿もない状態。読み取り不可投稿のみでも続きを読み込めるため空とはみなさない。
    public var isEmpty: Bool { itemIDs.isEmpty }

    /// 取得済み投稿と読み取り不可投稿のID一覧（IDの新しい順）。遅延配信で最上部に挿入した投稿も本来のID位置に配置し、ページネーションの基準位置に使う。
    /// 読み取り不可投稿も含めるのは、1ページ全体がデコード失敗した場合でも先へ進めるようにするため。
    /// フィルターで非表示にする投稿も含める。
    private var itemIDs: [String] {
        if let cached = state.derived.itemIDs { return cached }
        let shown = state.entries.compactMap { entry -> String? in
            switch entry {
            case .status(let status): status.id
            case .unreadable(let item): item.id
            case .gap, .notification, .pinned, .account, .notificationRequest, .search: nil
            }
        }
        let ids = state.hiddenStatuses.isEmpty && state.lateArrivalPositions.isEmpty
            ? shown
            : (shown + state.hiddenStatuses.map(\.id)).sorted { StatusID.isNewer($0, than: $1) }
        state.derived.itemIDs = ids
        return ids
    }

    /// 補完でこれより新しい投稿を取得する基準ID。投稿APIレスポンスで先行追加した自分の投稿は、ストリーミングや補完で確認できるまで基準に使わない。
    /// ギャップの新しい側の端も含める。端の投稿が削除されてもそこまでは読み込み済みまたはギャップに含まれており、その下から読むと同一範囲に重複したギャップができるため。
    private var fillBaseID: String? {
        Self.newest([itemIDs.first { !state.unconfirmedPostedIDs.contains($0) }] + gaps.map(\.newerID))
    }

    /// 古い側へ読み進める基準位置。取得済みの中で最古の投稿に加え、ギャップの古い側の端も含める。
    /// ギャップの端を含める理由は`fillBaseID`と同じ。
    private var tailID: String? {
        Self.oldest([itemIDs.last, state.oldestLoadedID] + gaps.map(\.olderID))
    }

    public var gaps: [TimelineGap] {
        state.entries.compactMap { entry in
            if case .gap(let gap) = entry { gap } else { nil }
        }
    }

    /// 直近の読み込みに失敗したギャップとそのエラー内容。ギャップ行内に失敗理由を表示するために使う。閉じたギャップは含めない。
    public var gapFailures: [String: ErrorPresentation] {
        let ids = Set(gaps.map(\.id))
        return state.failedGaps.filter { ids.contains($0.key) }
    }

    /// 最新ページで内容を置き換える。読み込み中の場合は何もせずnilを返す。
    ///
    /// `markerID`（サーバー保存済みの既読位置）を渡すと既読位置に設定する。最新ページより古ければ、
    /// 既読位置の直後に続く投稿と既読位置より古い投稿も読み込み、最新ページとの間が埋まらなければギャップを配置する
    /// （既読位置から続きを読めるようにするため）。
    /// サーバーがホームを再生成中の場合は既読位置周辺の取得は行わず、返された投稿の間をギャップにする。
    public func loadInitial(around markerID: String? = nil) async throws -> [Status]? {
        try await loadInitial { markerID }
    }

    /// 既読位置を最新ページと並行して取得する（最新ページ自体は既読位置に依存しないため）。
    /// - Parameter marker: サーバー保存済みの既読位置を取得するクロージャ。エラーを投げた場合は読み込み全体を失敗とする。
    public func loadInitial(marker: @escaping @Sendable () async throws -> String?) async throws -> [Status]? {
        guard !state.isLoading else { return nil }
        state.isLoading = true
        defer { state.isLoading = false }

        async let savedMarker = marker()
        let latest = try await fetch(TimelineQuery(limit: initialPageSize))
        let markerID = try await savedMarker
        var loaded = [latest]
        var loadedGaps: [TimelineGap] = []
        var unloadedTailID: String?
        if let markerID, !latest.isRegenerating, let oldestLatest = Self.oldestID(of: latest), StatusID.isNewer(oldestLatest, than: markerID) {
            let around = try await loadAroundMarker(markerID, below: oldestLatest)
            loaded += around.pages
            loadedGaps += around.gaps
            unloadedTailID = around.unloadedTailID
        }
        // 再生成中のレスポンスは結果が揃っておらず、返された投稿の間にも未出現の投稿が残っている可能性があるため、最新投稿から最古投稿までをギャップにする。
        // 最古投稿より下は古いページ読み込みで、最新投稿より上は次回の補完で取得する。
        if latest.isRegenerating, let newest = Self.newestID(of: latest), let oldest = Self.oldestID(of: latest), newest != oldest {
            loadedGaps.append(TimelineGap(newerID: newest, olderID: oldest))
        }
        let unique = Dictionary(loaded.flatMap(\.statuses).filter { !isDeleted($0) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        state.unreadableItems = Self.unique(loaded.flatMap(\.unreadable).filter { !state.deletedIDs.contains($0.id) })
        // 再読み込みしたタイムラインはIDの順に並べる。
        state.lateArrivalPositions = [:]
        // `Dictionary`の列挙順は実行ごとに変わるため、ID順にソートしてから渡す（フィルターで非表示にする投稿は渡された順序のまま保持するため）。
        rebuild(statuses: unique.values.sorted { StatusID.isNewer($0.id, than: $1.id) }, gaps: loadedGaps)
        state.oldestLoadedID = Self.oldest(unique.keys.map(Optional.some) + state.unreadableItems.map(\.id))
        state.unloadedTailID = unloadedTailID
        state.olderArrivals = []
        // 以前のタイムラインで未補完だった基準IDは新しいタイムライン範囲外にあるためクリアする（そこから読むと読み込み済み区間にギャップを作ってしまう）。
        // 再生成中であれば、最新投稿より上はその後新着が入っても次回補完時にその投稿を基準に読み込む。0件だった場合は最新ページから再読み込みする。
        state.unfilledSinceID = latest.isRegenerating ? Self.newestID(of: latest) : nil
        state.fillsFromLatestPage = latest.isRegenerating && latest.isEmpty
        state.refillsAfterLatestPage = false
        state.isRegenerating = latest.isRegenerating
        state.reachedEnd = latest.isEmpty && !latest.isRegenerating
        // 取得した投稿がすべてフィルターで非表示になり行が0件になると、次ページを読み込む契機が失われるため、表示可能な投稿が出るまで古いページを読み進める。
        // 追加読み込みに失敗した場合は空の状態に戻す。非表示の投稿だけが残ると空でない扱いになり、再読み込み時に初回読み込みからやり直せなくなるため。
        if state.entries.isEmpty, !state.reachedEnd, !state.isRegenerating, let oldestID = itemIDs.last {
            do {
                _ = try await fetchOlder(than: oldestID)
            } catch {
                state.unreadableItems = []
                rebuild(statuses: [], gaps: [])
                state.oldestLoadedID = nil
                state.reachedEnd = false
                throw error
            }
        }
        if let markerID {
            applySavedMarker(markerID)
        }
        return statuses
    }

    /// 既読位置の直後に続く投稿と既読位置より古い投稿を読み込み、最新ページとの間に配置するギャップと合わせて返す。
    /// 一部取得に失敗した場合は取得できた分だけを返し、最新ページから既読位置までをギャップにする（最新ページ自体は取得済みのため表示可能）。
    /// キャンセルと認証トークン失効は読み込み全体を失敗とする。
    /// - Parameter oldestLatest: 最新ページ内の最古の投稿ID。
    private func loadAroundMarker(_ markerID: String, below oldestLatest: String) async throws -> (pages: [TimelinePage], gaps: [TimelineGap], unloadedTailID: String?) {
        // 既読位置より古いページは、既読位置の直上の値を`max_id`にして直後のページと並行して取得する（起動から表示までの直列リクエスト回数を減らすため）。
        // 直後のページは既読位置の直上から返るため、その最古投稿を`max_id`にして読んだ場合と取得範囲は一致する。
        // ただし再生成中の直後ページは既読位置直上の投稿が欠落して返る可能性があるため、並行取得した結果は使わず、その最古投稿から再取得する。
        // 数値IDでなければ直上のIDを生成できないため、直後のページを取得してからその最古投稿を`max_id`にして取得する。
        // 呼び出し時点で即座にリクエストを発行するため2つのリクエスト順序は保証される。親Taskとは別Taskのため、直後ページで処理を打ち切るときと
        // 読み込みがキャンセルされたときはここでキャンセルする。
        let concurrentFromMarker = StatusID.justAbove(markerID).map { maxID in
            Task.immediate { @MainActor [fetch, pageSize] in await Result { try await fetch(TimelineQuery(maxID: maxID, limit: pageSize)) } }
        }
        defer { concurrentFromMarker?.cancel() }
        let afterMarker: TimelinePage
        do {
            afterMarker = try await fetch(TimelineQuery(minID: markerID, limit: pageSize))
        } catch where !Self.endsInitialLoad(error) {
            logger.error("load after marker failed: \(SciaLog.describe(error), privacy: .public)")
            // ギャップも末尾読み込みも境界の投稿を含めずに取得するため、既読位置の投稿自体は末尾読み込み時に`unloadedTailID`として取得する。
            // そのための`max_id`を生成できないID形式の場合はギャップを置かず、最新ページから古い方へ連続して読み込めるようにする。
            guard StatusID.justAbove(markerID) != nil else { return ([], [], nil) }
            return ([], [TimelineGap(newerID: oldestLatest, olderID: markerID)], markerID)
        }
        var gaps: [TimelineGap] = []
        let fromMarkerMaxID = Self.oldestID(of: afterMarker) ?? oldestLatest
        // ページ件数では間に投稿がないとは判断しない（指定上限より少なく返すサーバーでは上限未満でも間に投稿が残っているため）。
        // 間に投稿がなければ、ギャップ読み込み時に0件が返ってギャップが閉じる。
        // 再生成中のレスポンスは返された投稿の間にも未出現の投稿が残りうるため、返された最古投稿までをギャップにする。
        // 最新ページ取得後に増えた投稿が返る可能性もあるため、新しい側の端は「最新ページの最古投稿」と「返された最新投稿」のうち新しいほうにする。
        if afterMarker.isRegenerating {
            if let oldestAfterMarker = Self.oldestID(of: afterMarker), let newestAfterMarker = Self.newestID(of: afterMarker) {
                let newerID = Self.newer(oldestLatest, newestAfterMarker)
                if StatusID.isNewer(newerID, than: oldestAfterMarker) {
                    gaps.append(TimelineGap(newerID: newerID, olderID: oldestAfterMarker))
                }
            }
        } else if let newestAfterMarker = Self.newestID(of: afterMarker), StatusID.isNewer(oldestLatest, than: newestAfterMarker) {
            gaps.append(TimelineGap(newerID: oldestLatest, olderID: newestAfterMarker))
        }
        let fromMarkerResult = if let concurrentFromMarker, !afterMarker.isRegenerating {
            await withTaskCancellationHandler { await concurrentFromMarker.value } onCancel: { concurrentFromMarker.cancel() }
        } else {
            await Result { try await fetch(TimelineQuery(maxID: fromMarkerMaxID, limit: pageSize)) }
        }
        do {
            let fromMarker = try fromMarkerResult.get()
            if fromMarker.isRegenerating, let oldestFromMarker = Self.oldestID(of: fromMarker) {
                gaps.append(TimelineGap(newerID: fromMarkerMaxID, olderID: oldestFromMarker))
            }
            return ([afterMarker, fromMarker], gaps, nil)
        } catch where !Self.endsInitialLoad(error) {
            // 既読位置より古い投稿は、末尾の古いページ読み込みで取得できる。
            logger.error("load from marker failed: \(SciaLog.describe(error), privacy: .public)")
            return ([afterMarker], gaps, nil)
        }
    }

    private static func endsInitialLoad(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled || (error as? MastodonAPIError)?.isUnauthorized == true
    }

    /// 末尾より古いページを読み込み、新たに追加した投稿を返す。
    /// 読み込み中、終端に達している、またはまだ1件もない場合は何もせずnilを返す。
    public func loadOlder() async throws -> [Status]? {
        guard !state.isLoading, !state.reachedEnd, let oldestID = tailID else { return nil }
        state.isLoading = true
        defer { state.isLoading = false }

        // 末尾が未取得の投稿なら、その投稿自体を含めて読み込む。
        let maxID = state.unloadedTailID.flatMap { $0 == oldestID ? StatusID.justAbove($0) : nil } ?? oldestID
        let added = try await fetchOlder(than: maxID)
        state.unloadedTailID = nil
        return added + mergeOlderArrivals()
    }

    /// 退避していた末尾より古い新着のうち、末尾が下がってタイムライン範囲内に収まったものを挿入して返す。終端に達していればすべて挿入する。
    private func mergeOlderArrivals() -> [Status] {
        let tailID = tailID
        let reached = state.olderArrivals.filter { arrival in state.reachedEnd || tailID.map { !StatusID.isNewer($0, than: arrival.id) } ?? true }
        guard !reached.isEmpty else { return [] }
        let reachedIDs = Set(reached.map(\.id))
        state.olderArrivals.removeAll { reachedIDs.contains($0.id) }
        return merge(reached)
    }

    /// `oldestID`より古いページを読み込み、追加された投稿のうちタイムラインに表示されるものを返す。
    /// 取得した投稿がすべてフィルターで非表示になった場合は、表示可能な投稿または読み取り不可投稿が出るか、終端に達するまで読み続ける
    /// （末尾の行が表示されることが次ページ読み込みのトリガーであるため、行が増えないと読み込みが止まってしまう）。
    private func fetchOlder(than oldestID: String) async throws -> [Status] {
        var maxID = oldestID
        while true {
            let page = try await fetch(TimelineQuery(maxID: maxID, limit: pageSize))
            state.isRegenerating = page.isRegenerating
            let rowCount = state.entries.count
            let added = merge(page)
            guard !page.isRegenerating else {
                // 再生成中のレスポンスは返された投稿の間にも未出現の投稿が残りうるため、開始位置から返された最古投稿までをギャップにする。
                if let oldestFetched = Self.oldestID(of: page) {
                    rebuild(statuses: allStatuses, gaps: gaps + [TimelineGap(newerID: maxID, olderID: oldestFetched)])
                }
                return added
            }
            guard added.isEmpty, state.entries.count == rowCount else { return added }
            // 削除済み投稿やミュート・ブロック対象からの投稿のみだった場合はタイムラインに残らないため、そのページ最古の投稿の先へ進む。
            // 0件が返るか、`max_id`によらず同じページを返すサーバーで位置が進まなければ、終端とみなす。終端にしないと、末尾に近づくたびに同じページを読み込む。
            guard let next = page.ids.reduce(tailID, { oldest, id in oldest.map { Self.older($0, id) } ?? id }), !page.isEmpty, StatusID.isNewer(maxID, than: next) else {
                state.reachedEnd = true
                return added
            }
            maxID = next
        }
    }

    // MARK: - 切れていた間の補完

    /// ストリーミング切断中の投稿を読み込み、新たに追加された投稿を新しい順に返す。
    /// まだ1件もなければ最新ページを読み込む（ストリーミングに接続しないサーバーでは、ポーリング補完のみが空のホームに新着を届けるため）。
    /// そのページを読み込めるまでは、タイムラインに新着が入っても最新ページから読み込む（`fillLatestPage`を参照）。
    ///
    /// 読み込み済みの最新投稿より新しい範囲を、最新側から1ページ読み込む。取得した投稿とローカルの投稿の間にはギャップを配置し、
    /// 0件が返るまで読み切ったとは判断しない（指定上限より少なく返すサーバーでは、上限未満のページの下にも投稿が残っているため）。
    /// 再接続後に呼び出す。待機中に受信した新着が先に挿入されていても基準IDは読み込み開始前に決めるため、間の投稿を読み飛ばさない。
    /// 失敗時、またはサーバーがホームを再生成中で結果が揃っていない場合は、次回も同じ基準位置から読み込む。
    /// 再生成中でも投稿が返った場合は、返った中で最新の投稿より下をギャップにし、次回はその投稿から読み込む。
    ///
    /// 補完中に呼ばれた場合はその時点の基準を保持してnilを返し、現在の補完完了後に続けて読み込む
    /// （同じ基準で並行読み込みすると重複したギャップが2つできるため）。継続時は、現在の補完で取得済みの範囲より新しい箇所から読み込む。
    /// 現在の補完が再生成中で取得できなかった場合は、取得できなかった基準位置から再読み込みする。
    ///
    /// ページが上限件数に達していればローカルの投稿と繋がるまで最大`maxPages`ページ続けて読み込み、ギャップを残さないようにする。
    /// 上限未満のページなら、`maxPages`によらずギャップを1回は読み込み、間が空であることを確認して閉じる。
    /// 2ページ目以降の読み込みに失敗したらそこで中断し、残りをギャップとして残す（1ページ目の結果はすでに反映済みのため）。
    ///
    /// - Parameter progress: 1ページ読み込むごとに、この補完で新たに追加された投稿数を渡す。補完中の呼び出しでnilを返す場合は呼ばれない。
    public func fillFromLatest(maxPages: Int = 1, progress: ((Int) -> Void)? = nil) async throws -> [Status]? {
        guard !state.isFilling else {
            if state.fillsFromLatestPage {
                state.refillsAfterLatestPage = true
            } else if let newest = fillBaseID ?? state.unfilledSinceID {
                // 削除によりタイムラインが空になっていれば、現在の補完が使っている基準位置から再読み込みする。
                state.refillSinceID = state.refillSinceID.map { Self.older($0, newest) } ?? newest
            }
            return nil
        }
        state.isFilling = true
        defer { state.isFilling = false }

        var added: [Status] = []
        var firstSinceID = state.unfilledSinceID ?? fillBaseID
        if state.fillsFromLatestPage || firstSinceID == nil {
            let latest = try await fillLatestPage(progress: progress)
            added = latest.added
            guard let continuation = latest.continuationSinceID else { return added }
            firstSinceID = continuation
        }
        var next: String? = firstSinceID
        while let sinceID = next {
            state.unfilledSinceID = sinceID
            let page: TimelinePage
            do {
                page = try await fetch(TimelineQuery(sinceID: sinceID, limit: pageSize))
            } catch {
                if let refillSinceID = state.refillSinceID {
                    state.unfilledSinceID = Self.older(sinceID, refillSinceID)
                    state.refillSinceID = nil
                }
                throw error
            }
            // 再生成中のレスポンスは結果が揃っておらず、返された投稿の間にも、最新投稿より上にも未出現の投稿が残りうる。
            // 最新投稿より下はギャップにし、上は次回の補完でそこから読み込む。
            state.isRegenerating = page.isRegenerating
            let gapNewerID = page.isRegenerating ? Self.newestID(of: page) : Self.oldestID(of: page)
            state.unfilledSinceID = page.isRegenerating ? gapNewerID ?? sinceID : nil
            added += merge(page)
            progress?(added.count)
            if let gapNewerID {
                let gap = TimelineGap(newerID: gapNewerID, olderID: sinceID)
                rebuild(statuses: allStatuses, gaps: gaps + [gap])
                let isFull = page.count >= pageSize
                let addedBeforeGap = added.count
                added += await fillGap(gap.id, pages: isFull ? maxPages - 1 : max(maxPages - 1, 1)) { progress?(addedBeforeGap + $0) }
            }
            next = state.refillSinceID.map { refillSinceID in
                if let unfilledSinceID = state.unfilledSinceID {
                    // 再生成中だった。基準より古い側は読み込み済みまたはギャップに含まれている。
                    // これより新しい位置から再読み込みすると間を読み飛ばし、古い位置から再読み込みするとギャップが重なるため。
                    unfilledSinceID
                } else {
                    // 取得済み範囲を再読み込みすると、同じ範囲に重複したギャップができるため。
                    Self.newer(refillSinceID, Self.newestID(of: page) ?? sinceID)
                }
            }
            state.refillSinceID = nil
        }
        return added.sorted { StatusID.isNewer($0.id, than: $1.id) }
    }

    /// タイムラインが空のときの補完で最新ページを読み込む。成功するまで、タイムラインに新着が入っても次回の補完もここから読み込む。
    /// 読み込み中に補完が要求されたら、取得したページより新しい投稿を続けて読むための基準を返す。ページが空なら再度最新ページを読み込む。
    private func fillLatestPage(progress: ((Int) -> Void)?) async throws -> (added: [Status], continuationSinceID: String?) {
        var added: [Status] = []
        while true {
            state.fillsFromLatestPage = true
            let page: TimelinePage
            do {
                page = try await fetch(TimelineQuery(limit: pageSize))
            } catch {
                // 次回の補完も最新ページから読み込むため、読み込み中に要求された補完はそこに含まれる。
                state.refillsAfterLatestPage = false
                state.refillSinceID = nil
                throw error
            }
            // 再生成中で0件だった場合はまだ取得できていないため、次回の補完も最新ページから読み込む。
            // 返った投稿があれば、最新投稿より上はその後新着が入っても次回の補完がその投稿から読み込む。
            state.fillsFromLatestPage = page.isRegenerating && page.isEmpty
            state.unfilledSinceID = page.isRegenerating ? Self.newestID(of: page) : nil
            state.isRegenerating = page.isRegenerating
            added += merge(page)
            var newGaps: [TimelineGap] = []
            // 初回読み込みと同様に、再生成中なら返った投稿の間をギャップにする。最新投稿より上は次回の補完で読み込む。
            if page.isRegenerating, let newest = Self.newestID(of: page), let oldest = Self.oldestID(of: page), newest != oldest {
                newGaps.append(TimelineGap(newerID: newest, olderID: oldest))
            }
            // 読み込み中や前回失敗の後にタイムラインへ入った新着のうち取得ページより古いものは、遅延配信された投稿で連続性が分からず、
            // その間に未取得の投稿が残りうる。取得ページから古い側へ読み進める位置までをギャップにする。
            if let oldest = Self.oldestID(of: page), let bottom = tailID, StatusID.isNewer(oldest, than: bottom) {
                newGaps.append(TimelineGap(newerID: oldest, olderID: bottom))
            }
            if !newGaps.isEmpty {
                rebuild(statuses: allStatuses, gaps: gaps + newGaps)
            }
            state.reachedEnd = page.isEmpty && !page.isRegenerating
            progress?(added.count)
            guard state.refillsAfterLatestPage || state.refillSinceID != nil else { return (added, nil) }
            state.refillsAfterLatestPage = false
            state.refillSinceID = nil
            if let newest = Self.newestID(of: page) {
                return (added, newest)
            }
        }
    }

    /// ギャップをどちらの端から読み込むか。
    public enum GapDirection: Sendable {
        /// 新しい側の端から古い方向へ。上から読み進めてギャップに到達したときに使う。
        case fromNewer
        /// 古い側の端から新しい方向へ。下から遡ってギャップに到達したときに使う。
        case fromOlder
    }

    /// ギャップを読み込み、新たに追加された投稿を新しい順に返す。読み切れなかった分はギャップとして残す。
    /// 対象のギャップが存在しない、または読み込み中の場合は何もせずnilを返す。
    ///
    /// ギャップを閉じるのは0件が返ったときのみとする（指定上限より少なく返すサーバーでは、上限未満のページの先にも投稿が残っているため）。
    /// 上限件数に達したページなら続きは次の読み込みに任せる。上限未満のページならその場で1回だけ追加読み込みし、0件ならギャップを閉じる
    /// （中身が空のギャップを次回の再読み込みまで残さないため）。
    /// - Parameter progress: 読み込んだページで投稿が追加されるたびに、ここまでで追加された投稿数を渡す（上限未満ページ後の確認用読み込みを待たずに通知するため）。
    public func loadGap(_ id: String, from direction: GapDirection, progress: (Int) -> Void = { _ in }) async throws -> [Status]? {
        guard gaps.contains(where: { $0.id == id }), !state.loadingGapIDs.contains(id) else { return nil }
        state.loadingGapIDs.insert(id)
        state.failedGaps[id] = nil
        defer { state.loadingGapIDs.remove(id) }

        var added: [Status] = []
        for attempt in 0..<2 {
            // 読み込み中に削除等で並びが変わっていても、ギャップはIDで再検索する。
            guard let gap = gaps.first(where: { $0.id == id }) else { break }
            let page: TimelinePage
            do {
                page = try await fetch(Self.query(for: gap, from: direction, limit: pageSize))
            } catch {
                // キャンセルはエラーではないため、ギャップの失敗状態として記録しない。
                if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                    state.failedGaps[id] = ErrorPresentation(error)
                }
                // 確認用の2回目が失敗しても、1回目で取得した分は反映済みのため、ギャップを残してそのまま返す。
                guard attempt > 0 else { throw error }
                logger.error("gap confirmation failed: \(SciaLog.describe(error), privacy: .public)")
                break
            }
            let merged = merge(page)
            added += merged
            if !merged.isEmpty {
                progress(added.count)
            }
            guard shrink(gap, by: page, from: direction), page.count < pageSize, !page.isRegenerating else { break }
        }
        return added.sorted { StatusID.isNewer($0.id, than: $1.id) }
    }

    private static func query(for gap: TimelineGap, from direction: GapDirection, limit: Int) -> TimelineQuery {
        switch direction {
        case .fromNewer: TimelineQuery(maxID: gap.newerID, sinceID: gap.olderID, limit: limit)
        case .fromOlder: TimelineQuery(maxID: gap.newerID, minID: gap.olderID, limit: limit)
        }
    }

    /// 読み込んだページの分だけギャップの範囲を狭める。0件なら閉じる。
    /// 再生成中のページは結果が揃っておらず、返された投稿の間にも未出現の投稿が残りうるため、0件でなくても境界を動かさない。
    /// 読み込み中に他のギャップと統合されて範囲が変わっていた場合も境界を動かさない（ページは読み込み開始時の範囲に対する結果であり、広がった範囲まで読み込み済みとして扱わないため）。
    /// - Parameter fetched: 読み込み開始時点のギャップ。
    /// - Returns: ギャップが残っていればtrue。
    private func shrink(_ fetched: TimelineGap, by page: TimelinePage, from direction: GapDirection) -> Bool {
        var remaining = gaps
        guard let index = remaining.firstIndex(where: { $0.id == fetched.id }) else { return false }
        guard !page.isRegenerating, remaining[index] == fetched else { return true }
        if page.isEmpty {
            remaining.remove(at: index)
            rebuild(statuses: allStatuses, gaps: remaining)
            return false
        }
        switch direction {
        case .fromNewer:
            if let oldestFetched = Self.oldestID(of: page) {
                remaining[index] = remaining[index].narrowed(newerID: oldestFetched)
            }
        case .fromOlder:
            if let newestFetched = Self.newestID(of: page) {
                remaining[index] = remaining[index].narrowed(olderID: newestFetched)
            }
        }
        rebuild(statuses: allStatuses, gaps: remaining)
        return true
    }

    /// ギャップを新しい側から最大`pages`ページ読み込み、追加された投稿を返す。失敗したらそこで中断し、ギャップを残す。
    /// - Parameter progress: 1ページ読み込むごとに、ここまでで追加された投稿数を渡す。
    private func fillGap(_ id: String, pages: Int, progress: (Int) -> Void) async -> [Status] {
        var added: [Status] = []
        for _ in 0..<max(pages, 0) {
            guard gaps.contains(where: { $0.id == id }) else { break }
            do {
                let addedBefore = added.count
                guard let page = try await loadGap(id, from: .fromNewer, progress: { progress(addedBefore + $0) }) else { break }
                added += page
            } catch {
                logger.error("fill gap failed: \(SciaLog.describe(error), privacy: .public)")
                break
            }
        }
        return added
    }

    // MARK: - ストリーミング

    /// イベントを反映した結果。
    public enum EventResult: Equatable, Sendable {
        /// 表示に関わる変化はない。
        case none
        /// 保留キューが空の状態で新着を受信した。バッチ挿入のタイマーを開始する。
        case pendingStarted
        /// `state.entries`が変わった。
        case entriesChanged
    }

    /// 新着は保留キューに溜め、編集と削除は即座に反映する。
    public func receive(_ event: StreamingEvent) -> EventResult {
        switch event {
        case .update(let status):
            state.unconfirmedPostedIDs.remove(status.id)
            // ミュート・ブロック対象や削除済みの投稿は受信時点で破棄する（保留中に解除されるとマージ時に除外できなくなるため）。
            guard !isDeleted(status), !loadedIDs.contains(status.id), !state.pending.contains(where: { $0.id == status.id }) else {
                return .none
            }
            state.pending.append(status)
            return state.pending.count == 1 ? .pendingStarted : .none
        case .statusUpdate(let edited):
            // 読み取り不可投稿の編集内容がデコードできた場合は、読み取り不可行をその投稿に置き換える。
            // フィルター非表示の投稿だった場合は読み取り不可行が消えるだけなので、追加数ではなくエントリー配列の変化で判定する。
            if state.unreadableItems.contains(where: { $0.id == edited.id }) {
                let before = state.entries
                _ = merge([edited])
                return state.entries != before ? .entriesChanged : .none
            }
            return replace(edited) ? .entriesChanged : .none
        case .delete(let id):
            return removeStatus(id) ? .entriesChanged : .none
        case .notification, .filtersChanged, .notificationsMerged, .announcement, .announcementReaction, .announcementDelete, .emojiReaction, .unhandled:
            return .none
        }
    }

    /// 投稿APIのレスポンスで返った自分の投稿を、新着と同様に保留キューに溜める（ストリーミングの受信を待たずにタイムラインへ出すため）。
    ///
    /// ストリーミングで受信するか補完で読み込むまでは、補完の基準には使わない。サーバーは投稿を配信順に流すため、
    /// 自分の投稿より少し前に他人が投稿し未受信の投稿が存在しうる。受信前に切断して補完すると、それを見落とすため。
    /// 既読位置には他の投稿と同様に使う。自分の投稿より古い投稿が後から届いた場合は、他の遅延投稿と同じく上に挿入し未読に数える。
    ///
    /// 補完の基準にできる投稿が1件もないタイムライン（初回読み込み前・失敗後・空のホーム）には入れず、ストリーミングを待つ
    /// （入れてしまうとタイムラインが空でなくなり、再読み込みの代わりに続きを読み込む挙動になって最新ページと応答投稿の間を取得しなくなるため）。
    public func receivePosted(_ status: Status) -> EventResult {
        guard fillBaseID != nil else { return .none }
        let result = receive(.update(status))
        state.unconfirmedPostedIDs.insert(status.id)
        return result
    }

    /// 削除された投稿とそれをブーストした投稿を除外し、以後届いても追加しない。表示に関わる変化があればtrueを返す。
    @discardableResult
    public func removeStatus(_ id: Status.ID) -> Bool {
        state.deletedIDs.insert(id)
        // 元の投稿が消えると、それをブーストした投稿も表示できなくなる。
        state.pending.removeAll { $0.id == id || $0.reblog?.id == id }
        state.olderArrivals.removeAll { $0.id == id || $0.reblog?.id == id }
        state.unreadableItems.removeAll { $0.id == id }
        state.hiddenStatuses.removeAll { $0.id == id || $0.reblog?.id == id }
        let remaining = state.entries.filter { entry in
            switch entry {
            case .status(let status), .pinned(let status): status.id != id && status.reblog?.id != id
            case .unreadable(let item): item.id != id
            case .gap, .notification, .account, .notificationRequest, .search: true
            }
        }
        guard remaining.count != state.entries.count else { return false }
        state.entries = remaining
        return true
    }

    /// ミュートしたハッシュタグ付きの投稿とそのブーストを非表示にし、以後届いても表示しない。表示に関わる変化があればtrueを返す。
    /// ミュート後に読み込む投稿にはサーバーがフィルター結果を付与するが、ミュート前に開始した読み込みの結果や、別フィルターで非表示にして保持している投稿には付いていないため、
    /// 非表示対象のタグを保持しておく。破棄せずフィルター非表示の投稿と同様に別枠で保持し、ページネーションの基準位置には含める
    /// （1ページ全体がそのタグの投稿でも次の古いページを読めるようにするため）。解除時はフィルター期限切れ時と同様に次回の再構築時に復帰する。
    @discardableResult
    public func excludeTag(_ name: String) -> Bool {
        state.excludedTagKeys.insert(HashtagMute.matchingKey(for: name))
        let before = state.entries
        rebuild(statuses: allStatuses, gaps: gaps)
        return state.entries != before
    }

    /// ミュート解除または期限切れになったハッシュタグ付き投稿を再表示する。
    public func includeTag(_ name: String) {
        state.excludedTagKeys.remove(HashtagMute.matchingKey(for: name))
    }

    /// ミュートまたはブロックした相手の投稿、その人のブースト、その人の投稿のブーストを除外し、以後届いても追加しない。表示に関わる変化があればtrueを返す。
    /// サーバーはミュートやブロックをレスポンス後にタイムラインへ反映することがあり、Mastodonのドキュメントでも受信済み投稿をクライアント側で除外するよう求めている。
    @discardableResult
    public func excludeAccount(_ id: String) -> Bool {
        state.excludedAccountIDs.insert(id)
        // 更新中の`state`をクロージャ内で参照すると排他アクセス違反になるため、事前にローカル変数へ取り出す。
        let excluded = state.excludedAccountIDs
        state.pending.removeAll { Self.isFrom(excluded, $0) }
        state.olderArrivals.removeAll { Self.isFrom(excluded, $0) }
        state.hiddenStatuses.removeAll { Self.isFrom(excluded, $0) }
        let remaining = state.entries.filter { entry in
            switch entry {
            case .status(let status), .pinned(let status): !isFromExcludedAccount(status)
            case .unreadable, .gap, .notification, .account, .notificationRequest, .search: true
            }
        }
        guard remaining.count != state.entries.count else { return false }
        state.entries = remaining
        return true
    }

    /// ミュートやブロックを解除した相手の投稿を再び受け入れるようにする。除外済みの投稿は自動復元せず、再読み込み時に復元される。
    public func includeAccount(_ id: String) {
        state.excludedAccountIDs.remove(id)
    }

    /// 同じIDの投稿とそれをブーストした投稿の内容を差し替える。編集やお気に入り等の操作結果を反映する。
    /// サーバーが結果を再付与した投稿なので、ブーストに付いたフィルター結果も揃える。表示に関わる変化があればtrueを返す。
    @discardableResult
    public func replace(_ updated: Status) -> Bool {
        updateStatus(updated.id, adoptsFilterResults: true) { _ in updated }
    }

    /// 同じIDの投稿とそれをブーストした投稿の内容を`transform`で更新する。表示に関わる変化があればtrueを返す。
    /// 編集によりフィルターに一致するようになった投稿はタイムラインから除外し、一致しなくなった投稿は復帰させる。
    @discardableResult
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) -> Bool {
        updateStatus(id, adoptsFilterResults: false, transform)
    }

    private func updateStatus(_ id: Status.ID, adoptsFilterResults: Bool, _ transform: (Status) -> Status) -> Bool {
        state.pending = state.pending.map { Self.updating(id, in: $0, adoptsFilterResults: adoptsFilterResults, transform) }
        state.olderArrivals = state.olderArrivals.map { Self.updating(id, in: $0, adoptsFilterResults: adoptsFilterResults, transform) }
        let all = allStatuses
        let replaced = all.map { Self.updating(id, in: $0, adoptsFilterResults: adoptsFilterResults, transform) }
        guard replaced != all else { return false }
        let before = state.entries
        rebuild(statuses: replaced, gaps: gaps)
        return state.entries != before
    }

    /// 保留していた投稿を受信順に最上部へマージし、新たに追加された投稿を表示順に返す。
    ///
    /// タイムライン上の最新投稿よりIDが新しい投稿は、そのままIDの位置に入るため最上部になる。古い投稿は、その時点の最上部投稿の上に挿入する。
    /// 最上部の基準には挿入済み投稿と既読位置の基準IDも含める（挿入時の最上部投稿が削除されても、後続の投稿を挿入済み投稿や既読位置より下に入れないため）。
    /// 読み込み済みの末尾より古い投稿はまだ並べずに退避しておき、古いページを読み込んで末尾が下がった時点で並べる
    /// （末尾に追加すると次の古いページを読む際の`max_id`がずれて間の投稿を読み飛ばすため）。
    /// 読み取り不可投稿と同じIDの投稿は末尾にあっても置き換え、上には挿入せず元の位置に入れる（読み取り不可行がそこにあると認識済みのため）。
    /// 行の追加・削除のみを行い、残る行の内容は変更しない。画面側は既存行の内容を比較せずに再描画対象を決定する。
    public func flushPending() -> [Status] {
        defer { state.pending.removeAll() }
        var arrivals = state.pending
        let unreadableIDs = Set(state.unreadableItems.map(\.id))
        if !state.reachedEnd, let oldestID = tailID {
            let isInRange: (Status) -> Bool = { StatusID.isNewer($0.id, than: oldestID) || unreadableIDs.contains($0.id) }
            state.olderArrivals += arrivals.filter { !isInRange($0) }
            arrivals = arrivals.filter(isInRange)
        }
        let known = loadedIDs
        var topID = ([itemIDs.first, state.lastReadPosition?.anchorID] + state.lateArrivalPositions.values.map(\.anchorID))
            .compactMap(\.self)
            .max { StatusID.isNewer($1, than: $0) }
        for arrival in arrivals where !known.contains(arrival.id) && !unreadableIDs.contains(arrival.id) {
            if let top = topID, !StatusID.isNewer(arrival.id, than: top) {
                state.lateArrivalSequence += 1
                let position = DisplayPosition(anchorID: top, sequence: state.lateArrivalSequence)
                state.lateArrivalPositions[arrival.id] = position
            } else {
                topID = arrival.id
            }
        }
        return merge(arrivals, insertsIntoEntries: true)
    }

    // MARK: - 未読

    /// 画面に表示された投稿を既読にする。既読位置は新しい方へだけ進む。
    /// - Returns: タイムラインの既読位置が進んだかどうか。進まなければ未読数も変わらない。
    @discardableResult
    public func markRead(_ ids: some Sequence<String>) -> Bool {
        let ids = Array(ids)
        return advanceRead(to: ids, positions: ids.map(position(of:)))
    }

    @discardableResult
    private func advanceRead(to ids: [String], positions: [DisplayPosition]) -> Bool {
        state.lastReadID = Self.advanced(state.lastReadID, to: ids)
        #if DEBUG
        state.lastSavableReadID = Self.advanced(state.lastSavableReadID, to: ids.filter { !debugLocalOnlyIDs.contains($0) })
        #endif
        guard let top = positions.max(by: { $1.isAbove($0) }), state.lastReadPosition.map({ top.isAbove($0) }) ?? true else { return false }
        state.lastReadPosition = top
        return true
    }

    private static func advanced(_ current: String?, to ids: [String]) -> String? {
        guard let newest = ids.max(by: { StatusID.isNewer($1, than: $0) }) else { return current }
        if let current, !StatusID.isNewer(newest, than: current) { return current }
        return newest
    }

    #if DEBUG
    /// サーバーに存在しないデバッグ用投稿のID。閲覧するとローカルでは既読になるが、サーバーに保存する既読位置には使わない
    /// （保存すると、実際の投稿がそれを追い越すまで前回の既読位置から読み始められなくなるため）。
    /// リンクカードの再取得対象にも含めない（サーバーに存在しない投稿を取得する無駄なリクエストになるため）。
    public var debugLocalOnlyIDs: Set<String> = []
    #endif

    /// サーバーに保存された既読位置を取り込む。他の端末で読み進めていれば、未読がその分減る。
    /// 既読位置はIDの位置として取り込む。同じIDの投稿が遅延配信されて最上部に挿入されていても、その位置にすると下にある未読まで既読になるため。
    public func applySavedMarker(_ id: String) {
        advanceRead(to: [id], positions: [DisplayPosition(anchorID: id, sequence: 0)])
        markSaved(id)
    }

    /// サーバーへ保存すべき既読位置。保存済みより進んでいなければnil。
    public var readIDToSave: String? {
        #if DEBUG
        let candidate = state.lastSavableReadID
        #else
        let candidate = state.lastReadID
        #endif
        guard let candidate else { return nil }
        if let savedReadID = state.savedReadID, !StatusID.isNewer(candidate, than: savedReadID) { return nil }
        return candidate
    }

    /// 既読位置をサーバーに保存済みとして記録する。保存済み位置は新しい方へだけ進む。
    public func markSaved(_ id: String) {
        if let savedReadID = state.savedReadID, !StatusID.isNewer(id, than: savedReadID) { return }
        state.savedReadID = id
    }

    /// 既読位置より上にある読み込み済み投稿の件数。既読位置が未定なら0。
    public var unreadCount: Int {
        guard let lastReadPosition = state.lastReadPosition else { return 0 }
        return state.entries.lazy.compactMap(\.status).prefix { self.position(of: $0.id).isAbove(lastReadPosition) }.count
    }

    /// 既読位置より上にギャップがあり、実際の未読数が`unreadCount`より多い状態かどうか。
    /// ギャップは新しい側の端の投稿（およびその上に挿入した投稿）の直下に並ぶため、新しい側の端と既読位置の基準IDを比較する。
    public var hasUnloadedUnread: Bool {
        guard let lastReadPosition = state.lastReadPosition else { return false }
        return state.entries.contains { entry in
            guard case .gap(let gap) = entry else { return false }
            return StatusID.isNewer(gap.newerID, than: lastReadPosition.anchorID)
        }
    }

    #if DEBUG
    /// 新しい方から`count`件の投稿とその間のギャップを破棄する。切断中に投稿を取りこぼした状態を実データで再現するデバッグ用メソッド。
    public func debugForgetNewest(_ count: Int) {
        let remaining = Array(statuses.sorted { StatusID.isNewer($0.id, than: $1.id) }.dropFirst(count))
        let newestKept = remaining.first?.id
        state.unreadableItems.removeAll { item in newestKept.map { StatusID.isNewer(item.id, than: $0) } ?? true }
        let hiddenKept = state.hiddenStatuses.filter { status in newestKept.map { !StatusID.isNewer(status.id, than: $0) } ?? false }
        // 新しい側の端の投稿を破棄したギャップは、補完で再読み込みする範囲に含まれるため削除する。
        rebuild(statuses: remaining + hiddenKept, gaps: gaps.filter { gap in newestKept.map { !StatusID.isNewer(gap.newerID, than: $0) } ?? false })
    }
    #endif

    // MARK: - 並べ替え

    /// ページの投稿と読み取り不可投稿のうち未登録のものを追加し、追加された投稿を新しい順に返す。
    private func merge(_ page: TimelinePage) -> [Status] {
        state.unconfirmedPostedIDs.subtract(page.statuses.map(\.id))
        let known = Set(itemIDs)
        let newUnreadable = page.unreadable.filter { !known.contains($0.id) && !state.deletedIDs.contains($0.id) }
        state.unreadableItems = Self.unique(state.unreadableItems + newUnreadable)
        state.oldestLoadedID = Self.oldest([state.oldestLoadedID] + newUnreadable.map(\.id))
        let added = merge(page.statuses)
        if added.isEmpty, !newUnreadable.isEmpty {
            rebuild(statuses: allStatuses, gaps: gaps)
        }
        return added
    }

    /// 未登録の投稿を追加し、追加された投稿のうちタイムラインに表示されるものを表示順に返す。
    /// - Parameter insertsIntoEntries: 現在の並びに直接差し込むかどうか。読み取り不可投稿やギャップを変更していない場合のみ使用できる。
    private func merge(_ incoming: [Status], insertsIntoEntries: Bool = false) -> [Status] {
        let known = loadedIDs
        let added = Dictionary(incoming.filter { !known.contains($0.id) && !isDeleted($0) }.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
            .values
            .sorted { position(of: $0.id).isAbove(position(of: $1.id)) }
        guard !added.isEmpty else { return [] }
        state.oldestLoadedID = Self.oldest([state.oldestLoadedID] + added.map(\.id))
        if !insertsIntoEntries || !insert(added) {
            rebuild(statuses: allStatuses + added, gaps: gaps)
        }
        let now = self.now()
        return added.filter { !isFilteredOut($0, now: now) }
    }

    /// `rebuild`と同じ並びになるよう、ソート済みの`added`を現在の並びへ差し込む。差し込めなければfalseを返す。
    /// 流れの速いタイムラインで挿入のたびに全件を再ソートすると負荷が高くなるため。
    /// 現在の並びは`rebuild`で構築したあと行の削除しか行っていないため、`rebuild`の並び順が保たれている。
    /// フィルターで非表示にした投稿は、フィルター期限切れ時にタイムラインへ復帰する。`rebuild`は再構築ごとにフィルターを再評価するため、
    /// 復帰すべき投稿があれば全件を再構築する（表示していた投稿が後からフィルターに一致するようになることはない）。
    private func insert(_ added: [Status]) -> Bool {
        let now = self.now()
        guard !state.hiddenStatuses.contains(where: { !isFilteredOut($0, now: now) }) else { return false }
        let addedIDs = Set(added.map(\.id))
        // 全件から再構築せず、追加分のIDを加えて再利用する。プロパティを一度nilにしてから追加し、CoWによるSetのコピーを避ける。
        var loadedIDs = self.loadedIDs
        state.derived.loadedIDs = nil
        loadedIDs.formUnion(addedIDs)
        var items: [(position: DisplayPosition, entry: TimelineEntry)] = []
        for status in added {
            if isFilteredOut(status, now: now) {
                state.hiddenStatuses.append(status)
            } else {
                items.append((position(of: status.id), .status(status)))
            }
        }
        state.unreadableItems.removeAll { addedIDs.contains($0.id) }
        var result: [TimelineEntry] = []
        result.reserveCapacity(state.entries.count + items.count)
        var itemIndex = items.startIndex
        for entry in state.entries {
            if case .unreadable(let item) = entry, addedIDs.contains(item.id) { continue }
            while itemIndex < items.endIndex, isPlaced(items[itemIndex].position, above: entry) {
                result.append(items[itemIndex].entry)
                itemIndex += 1
            }
            result.append(entry)
        }
        result.append(contentsOf: items[itemIndex...].map(\.entry))
        state.entries = result
        state.derived.loadedIDs = loadedIDs
        return true
    }

    /// `rebuild`の並びで`position`の投稿が`entry`より上に配置されるかどうか。ギャップは新しい側の端のIDより古い投稿の上に配置する。
    private func isPlaced(_ position: DisplayPosition, above entry: TimelineEntry) -> Bool {
        switch entry {
        case .status(let status): position.isAbove(self.position(of: status.id))
        case .unreadable(let item): position.isAbove(self.position(of: item.id))
        case .gap(let gap): !StatusID.isNewer(gap.newerID, than: position.anchorID)
        case .notification, .pinned, .account, .notificationRequest, .search: false
        }
    }

    /// 投稿と読み取り不可投稿をIDの新しい順に並べ、遅延配信投稿は挿入位置に配置し、ギャップを新しい側の端の投稿（およびその上に挿入した投稿）の直下に配置する。
    /// 範囲が重なるギャップは1つに統合する（並行読み込みがそれぞれの開始位置からギャップを配置すると範囲が重なることがあるため）。
    /// 読み取り不可投稿は同IDの投稿が取得できていれば除外する。フィルター非表示の投稿は並べず別枠で保持する。
    private func rebuild(statuses: [Status], gaps: [TimelineGap]) {
        let statusIDs = Set(statuses.map(\.id))
        state.unreadableItems.removeAll { statusIDs.contains($0.id) }
        let now = self.now()
        state.hiddenStatuses = statuses.filter { isFilteredOut($0, now: now) }
        let shown = state.hiddenStatuses.isEmpty ? statuses : statuses.filter { !isFilteredOut($0, now: now) }
        let items = (shown.map { (position(of: $0.id), TimelineEntry.status($0)) } + state.unreadableItems.map { (position(of: $0.id), TimelineEntry.unreadable($0)) })
            .sorted { $0.0.isAbove($1.0) }
        let sortedGaps = Self.merged(gaps)
        var result: [TimelineEntry] = []
        result.reserveCapacity(items.count + sortedGaps.count)
        var gapIndex = sortedGaps.startIndex
        for (position, item) in items {
            while gapIndex < sortedGaps.endIndex, StatusID.isNewer(sortedGaps[gapIndex].newerID, than: position.anchorID) {
                result.append(.gap(sortedGaps[gapIndex]))
                gapIndex += 1
            }
            result.append(item)
        }
        result.append(contentsOf: sortedGaps[gapIndex...].map(TimelineEntry.gap))
        state.entries = result
    }

    /// ギャップを新しい側の端の新しい順に並べ、範囲が重なるものを1つに統合する。
    /// 統合後のギャップは、新しい側の端に最も新しいギャップのIDを引き継ぐ（新しい側からギャップ読み込み中でも継続して範囲を狭められるようにするため）。
    private static func merged(_ gaps: [TimelineGap]) -> [TimelineGap] {
        var result: [TimelineGap] = []
        for gap in gaps.sorted(by: { StatusID.isNewer($0.newerID, than: $1.newerID) }) {
            if let last = result.last, StatusID.isNewer(gap.newerID, than: last.olderID) {
                result[result.count - 1] = last.widened(olderID: older(last.olderID, gap.olderID))
            } else {
                result.append(gap)
            }
        }
        return result
    }

    private func position(of id: String) -> DisplayPosition {
        state.lateArrivalPositions[id] ?? DisplayPosition(anchorID: id, sequence: 0)
    }

    /// フィルターの「隠す」に一致した投稿、またはミュートしたハッシュタグ付きの投稿。
    private func isFilteredOut(_ status: Status, now: Date) -> Bool {
        hasExcludedTag(status) || filtering?.verdict(for: status, now: now).isHidden ?? false
    }

    private func isDeleted(_ status: Status) -> Bool {
        state.deletedIDs.contains(status.id) || status.reblog.map { state.deletedIDs.contains($0.id) } ?? false || isFromExcludedAccount(status)
    }

    /// ミュートしたハッシュタグ付きの投稿またはそのブースト。自分の投稿はサーバーのフィルターと同様に除外しない（docs/filters.md）。
    private func hasExcludedTag(_ status: Status) -> Bool {
        guard !state.excludedTagKeys.isEmpty, status.displayed.account.id != filtering?.myAccountID else { return false }
        return state.excludedTagKeys.contains { status.hasTag(matching: $0) }
    }

    /// ミュートまたはブロックした相手の投稿、その人のブースト、またはその人の投稿のブースト。
    private func isFromExcludedAccount(_ status: Status) -> Bool {
        Self.isFrom(state.excludedAccountIDs, status)
    }

    private static func isFrom(_ accountIDs: Set<String>, _ status: Status) -> Bool {
        accountIDs.contains(status.account.id) || status.reblog.map { accountIDs.contains($0.account.id) } ?? false
    }

    private static func older(_ lhs: String, _ rhs: String) -> String {
        StatusID.isNewer(lhs, than: rhs) ? rhs : lhs
    }

    private static func newer(_ lhs: String, _ rhs: String) -> String {
        StatusID.isNewer(lhs, than: rhs) ? lhs : rhs
    }

    /// nilを除いた中で最も新しいID。
    private static func newest(_ ids: [String?]) -> String? {
        ids.compactMap(\.self).max { StatusID.isNewer($1, than: $0) }
    }

    /// nilを除いた中で最も古いID。
    private static func oldest(_ ids: [String?]) -> String? {
        ids.compactMap(\.self).min { StatusID.isNewer($1, than: $0) }
    }

    /// ページ内で最も新しいID（読み取り不可投稿も含める）。
    private static func newestID(of page: TimelinePage) -> String? {
        page.ids.max { StatusID.isNewer($1, than: $0) }
    }

    /// ページ内で最も古いID（読み取り不可投稿も含める）。
    private static func oldestID(of page: TimelinePage) -> String? {
        page.ids.min { StatusID.isNewer($1, than: $0) }
    }

    /// 同じIDは1つにまとめる。
    private static func unique(_ items: [UnreadableItem]) -> [UnreadableItem] {
        var seen: Set<String> = []
        return items.filter { seen.insert($0.id).inserted }
    }

    /// - Parameter adoptsFilterResults: ブーストを更新する際、フィルター結果も元の投稿に揃える。`Status.replacingReblog(with:adoptsFilterResults:)`を参照。
    static func updating(_ id: Status.ID, in status: Status, adoptsFilterResults: Bool = false, _ transform: (Status) -> Status) -> Status {
        if status.id == id { return transform(status) }
        if let reblog = status.reblog {
            if reblog.id == id { return status.replacingReblog(with: transform(reblog), adoptsFilterResults: adoptsFilterResults) }
            let updated = updatingQuoted(id, in: reblog, transform)
            return updated == reblog ? status : status.replacingReblog(with: updated, adoptsFilterResults: adoptsFilterResults)
        }
        return updatingQuoted(id, in: status, transform)
    }

    /// 引用元が`id`であれば引用元に`transform`を適用する。引用カード上から行ったお気に入りやブックマークの結果をカード表示にも反映するため。
    /// 反映しないとカードは操作前の状態のままになり、再操作時に取り消しではなく同じ操作を再送信してしまう。
    /// ネストした引用元はIDのみで届くため、1段のみ対象とする。
    static func updatingQuoted(_ id: Status.ID, in status: Status, _ transform: (Status) -> Status) -> Status {
        guard let quote = status.quote, let quoted = quote.quotedStatus, quoted.id == id else { return status }
        return status.replacingQuote(Quote(state: quote.rawState, quotedStatus: transform(quoted), quotedStatusID: quote.quotedStatusID))
    }
}
