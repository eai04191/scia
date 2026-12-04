public import Foundation
import os

/// サーバー側の非同期処理が完了する前に受信したため、再取得する投稿の理由。
public struct StatusRefreshNeeds: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// サーバーがまだリンクカードを付与していない。
    /// Mastodonは投稿を配信したあとに非同期でリンク先を取得してカードを付与し、完了してもストリーミングイベントを送らない。
    /// 自サーバーの投稿には数秒で付くが、他サーバーの投稿は受信から0〜60秒のランダムな遅延後に取得される。
    /// 取得ジョブは低優先度キューに入るため、高負荷なサーバーではさらに遅れる。
    public static let linkCard = StatusRefreshNeeds(rawValue: 1 << 0)
    /// 引用または引用元内のネストした引用が承認待ち状態。
    /// Mastodonは他サーバーの投稿の引用承認を確認できなかった場合、承認待ちのまま配信し、後から再確認する。
    /// 確認完了イベントは投稿者のフォロワーのホームにしかストリーミング配信されない（ネストした引用は、引用元の投稿者のフォロワーにしか流れない）。
    public static let pendingQuote = StatusRefreshNeeds(rawValue: 1 << 1)

    /// `status`を再取得する理由。ブーストの場合はブーストされた投稿を渡す。
    public init(_ status: Status) {
        self.init(status, card: LinkCard(status: status))
    }

    /// `status`を再取得する理由。`card`には`status`から生成済みのリンクカードを渡す。
    /// 生成済みカードを再利用するため（カード生成は本文HTMLの解析を伴うため、スクロールごとに生成すると負荷が高い）。
    public init(_ status: Status, card: LinkCard?) {
        self = []
        if case .link = card { insert(.linkCard) }
        if status.quote?.state == .pending || status.quote?.quotedStatus?.quote?.state == .pending { insert(.pendingQuote) }
    }
}

/// サーバー側の非同期処理が完了する前に受信した投稿を再取得するためのスケジュール。再取得理由は`StatusRefreshNeeds`で判定する。
///
/// いずれの処理も完了まで数秒〜数分かかるため、対象投稿を初めて表示してから`firstDelay`経過後から`giveUpAfter`まで再取得を試みる。
/// 再取得は投稿ごとに個別送信せず、`interval`ごとに待機中の投稿をまとめてバッチ取得する。
/// 対象投稿がどれだけ流れてきてもリクエスト頻度は`interval`に1回以下となり、トークン単位のレート制限（Mastodonのデフォルトは5分間に300回）の1割以内に収まる。
/// 画面外にある投稿は再取得せず、再表示されたときに`giveUpAfter`を過ぎていても1回だけ再取得する（スケジュール自体は破棄しない）。
/// 一度見かけて画面を離れている間にサーバー側の処理が完了しても、ローカルの投稿データは過去のまま更新されないためである。
/// 投稿作成から`maximumAge`以上経過している投稿は、初回表示時に待機せず即座に1回だけ再取得する（生成直後に受信したまま表示されずに時間が経った投稿を救うため）。
/// スケジュールはアプリ起動中のみ保持する（1件あたりのサイズは小さく、蓄積してもメモリを圧迫しない）。
/// Mastodonは投稿編集時にカードを削除して再取得するため、スケジュールは投稿のバージョン（IDと編集日時のペア）単位で管理する。
public struct StatusRefreshSchedule: Sendable {
    /// 投稿のバージョン。
    public struct Version: Hashable, Sendable {
        public let statusID: Status.ID
        public let editedAt: Date?

        public init(_ status: Status) {
            self.init(statusID: status.id, editedAt: status.editedAt)
        }

        init(statusID: Status.ID, editedAt: Date?) {
            self.statusID = statusID
            self.editedAt = editedAt
        }
    }

    /// 1件分の再取得試行情報。
    public struct Attempt: Sendable, Equatable {
        public let version: Version
        /// 初回表示時刻。
        public let firstSeen: Date
        /// 今回の試行を含めた累計再取得回数。
        public let count: Int
        /// これが最後の試行であり、未完了なら諦めるかどうか。
        public let isFinal: Bool
    }

    /// 初回表示から何秒後に最初の再取得を行うか。自サーバーの投稿であればこの時点でカードが付与されている。
    public static let firstDelay: TimeInterval = 3
    /// 再取得リクエストの間隔。サーバー側で処理が完了してから画面に反映されるまでの遅延は最大でこの間隔となる。
    public static let interval: TimeInterval = 10
    /// 初回表示から何秒経過したら再取得を打ち切るか。他サーバー投稿の最大1分の遅延・キュー待ち・取得所要時間を考慮した値。
    public static let giveUpAfter: TimeInterval = 180
    /// 作成（編集済みの場合は編集）からこれ以上経過した投稿は、サーバー処理が完了済みとみなして待機せず1回だけ再取得する。
    public static let maximumAge: TimeInterval = 600

    private struct Entry: Sendable {
        let firstSeen: Date
        /// 初回再取得予定時刻。
        let firstDate: Date
        /// この時刻を過ぎた試行で打ち切る。
        let giveUpDate: Date
        /// 試行回数。
        var attempts = 0
        /// 最終試行時刻。1回のバッチ上限件数を超えた場合、最も長く再取得していない投稿を優先するために使う。
        var lastAttempt: Date?

        init(firstSeen: Date, isOld: Bool) {
            self.firstSeen = firstSeen
            firstDate = isOld ? firstSeen : firstSeen.addingTimeInterval(StatusRefreshSchedule.firstDelay)
            giveUpDate = isOld ? firstSeen : firstSeen.addingTimeInterval(StatusRefreshSchedule.giveUpAfter)
        }
    }

    private var entries: [Version: Entry] = [:]
    /// 再取得が完了したバージョン（処理完了・打ち切り・サーバー上から削除済み）。
    private var finished: Set<Version> = []
    /// 最後に再取得リクエストを送信した時刻。
    private var lastRequest: Date?

    public init() {}

    /// 再取得対象となる投稿を観測したときに呼び、未登録の投稿のスケジュールを作成する。ブーストの場合はブーストされた投稿を渡す。
    public mutating func note(_ statuses: [Status], now: Date) {
        for status in statuses {
            let version = Version(status)
            guard entries[version] == nil, !finished.contains(version), !StatusRefreshNeeds(status).isEmpty else { continue }
            let isOld = now.timeIntervalSince(status.editedAt ?? status.createdAt) > Self.maximumAge
            entries[version] = Entry(firstSeen: now, isOld: isOld)
        }
    }

    /// `now`時点で再取得すべき投稿を返す。前回のリクエストから`interval`経過していれば、表示中でかつ初回試行時刻を過ぎた投稿を
    /// 最終試行が古い順に最大`limit`件返し、試行済みとして記録する。打ち切り時刻に達した投稿は完了済みに移す。
    public mutating func due(now: Date, visible: Set<Version>, limit: Int) -> [Attempt] {
        if let lastRequest, now < lastRequest.addingTimeInterval(Self.interval) { return [] }
        let due = entries
            .filter { visible.contains($0.key) && $0.value.firstDate <= now }
            .sorted { lhs, rhs in
                let left = (lhs.value.lastAttempt ?? .distantPast, lhs.value.firstSeen, lhs.key.statusID)
                let right = (rhs.value.lastAttempt ?? .distantPast, rhs.value.firstSeen, rhs.key.statusID)
                return left < right
            }
            .prefix(limit)
        guard !due.isEmpty else { return [] }
        lastRequest = now
        return due.map { version, entry in
            var entry = entry
            entry.attempts += 1
            entry.lastAttempt = now
            let isFinal = now >= entry.giveUpDate
            if isFinal {
                entries[version] = nil
                finished.insert(version)
            } else {
                entries[version] = entry
            }
            return Attempt(version: version, firstSeen: entry.firstSeen, count: entry.attempts, isFinal: isFinal)
        }
    }

    /// 表示中の投稿のうち、次に再取得すべき時刻。対象がなければnil。
    public func nextDate(visible: Set<Version>) -> Date? {
        guard let first = entries.filter({ visible.contains($0.key) }).map(\.value.firstDate).min() else { return nil }
        guard let lastRequest else { return first }
        return max(first, lastRequest.addingTimeInterval(Self.interval))
    }

    /// 再取得が不要になったバージョンを完了済みにする（処理完了またはサーバー上から削除済み）。
    public mutating func finish(_ versions: some Sequence<Version>) {
        for version in versions {
            entries[version] = nil
            finished.insert(version)
        }
    }
}

/// サーバー側の非同期処理が完了する前に受信した投稿について、画面表示中のものだけをスケジュールに従ってバッチ再取得し、表示へ反映する。
/// セッションごとに1つ保持し、ホーム・通知・プロフィールの各タイムラインから表示中の投稿を受け取る。
@MainActor
public final class StatusRefresher {
    public typealias Fetch = @Sendable ([Status.ID]) async throws -> [Status]
    /// 再取得した投稿を反映するコールバック。表示中の全タイムラインで、該当投稿とそれをブーストした投稿に新しい内容を反映する。
    public typealias Apply = @MainActor (Status) -> Void

    private let fetch: Fetch
    private let apply: Apply
    private let now: @MainActor () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private var schedule = StatusRefreshSchedule()
    /// タイムラインごとの、現在表示中で再取得理由のある投稿。
    private var visible: [ObjectIdentifier: [Status]] = [:]
    private var loop: Task<Void, Never>?
    /// 再取得レスポンスを待機中かどうか。待機中に表示投稿が変わっても結果を破棄しないよう、実行ループを再作成しない。
    private var isFetching = false
    /// サーバーが複数投稿の一括取得APIに非対応かどうか。非対応ならこのセッションでは再取得を行わない。
    private var isUnsupported = false
    /// セッションが停止済みかどうか。停止後は再取得を行わない。
    private var isStopped = false
    private let logger = SciaLog.logger(category: "timeline")

    public init(
        fetch: @escaping Fetch,
        apply: @escaping Apply,
        now: @escaping @MainActor () -> Date = SystemTime.now,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await SystemTime.clock.sleep(for: $0) }
    ) {
        self.fetch = fetch
        self.apply = apply
        self.now = now
        self.sleep = sleep
    }

    public convenience init(client: MastodonClient, apply: @escaping Apply) {
        self.init(fetch: { try await client.statuses($0) }, apply: apply)
    }

    /// `source`のタイムライン上で現在表示されており、再取得理由のある投稿一覧を通知する。非表示になったら空配列を渡す。
    public func setVisible(_ statuses: [Status], from source: AnyObject) {
        guard !isUnsupported, !isStopped else { return }
        visible[ObjectIdentifier(source)] = statuses
        schedule.note(statuses, now: now())
        guard !isFetching else { return }
        loop?.cancel()
        loop = Task { [weak self] in await self?.run() }
    }

    /// セッション停止時に呼ぶ。再取得の実行ループをキャンセルし、以後再取得を行わない。
    public func stop() {
        isStopped = true
        loop?.cancel()
    }

    /// 再取得の待機ループが終了するまで待つ（テスト用）。
    func waitUntilIdle() async {
        while let loop {
            await loop.value
            if loop == self.loop { return }
        }
    }

    private var visibleVersions: Set<StatusRefreshSchedule.Version> {
        Set(visible.values.joined().map(StatusRefreshSchedule.Version.init))
    }

    private func run() async {
        while !Task.isCancelled, !isUnsupported, !isStopped {
            let versions = visibleVersions
            let due = schedule.due(now: now(), visible: versions, limit: MastodonClient.multipleStatusesLimit)
            if !due.isEmpty {
                await refresh(due)
                continue
            }
            guard let next = schedule.nextDate(visible: versions) else { return }
            let wait = max(next.timeIntervalSince(now()), 0)
            guard (try? await sleep(.seconds(wait))) != nil else { return }
        }
    }

    private func refresh(_ attempts: [StatusRefreshSchedule.Attempt]) async {
        let ids = attempts.map(\.version.statusID)
        isFetching = true
        defer { isFetching = false }
        do {
            // スクロール等のユーザー操作を起点とするTask内であっても、再取得自体はアプリが自動送信するものなので、レート制限中の一時停止時は送信を控える。
            let fetch = fetch
            let statuses = try await RequestPurpose.$current.withValue(.display) {
                try await fetch(ids)
            }
            // 一部の要素だけが先行して完了した場合も、その分を先に反映する。
            for status in statuses {
                apply(status)
            }
            // 処理が完了した投稿と、レスポンスに含まれなかった投稿（削除済みまたは閲覧不可）は再取得を終了する。
            let settledIDs = Set(statuses.filter { StatusRefreshNeeds($0).isEmpty }.map(\.id))
            let finishedIDs = settledIDs.union(Set(ids).subtracting(statuses.map(\.id)))
            schedule.finish(attempts.map(\.version).filter { finishedIDs.contains($0.statusID) })
            logger.info("status refresh requested=\(ids.count, privacy: .public) settled=\(settledIDs.count, privacy: .public)")
            logOutcomes(of: attempts, settledIDs: settledIDs)
        } catch is FeatureUnavailable {
            isUnsupported = true
        } catch {
            logger.error("status refresh failed: \(SciaLog.describe(error), privacy: .public)")
            logOutcomes(of: attempts, settledIDs: [])
        }
    }

    /// リトライ間隔や打ち切り時間を見直せるよう、完了までの経過時間と打ち切りログを記録する。
    private func logOutcomes(of attempts: [StatusRefreshSchedule.Attempt], settledIDs: Set<Status.ID>) {
        let now = now()
        for attempt in attempts {
            let elapsed = Int(now.timeIntervalSince(attempt.firstSeen).rounded())
            if settledIDs.contains(attempt.version.statusID) {
                logger.info("status refresh settled elapsed=\(elapsed, privacy: .public)s attempts=\(attempt.count, privacy: .public)")
            } else if attempt.isFinal {
                logger.info("status refresh gave up elapsed=\(elapsed, privacy: .public)s attempts=\(attempt.count, privacy: .public)")
            }
        }
    }
}
