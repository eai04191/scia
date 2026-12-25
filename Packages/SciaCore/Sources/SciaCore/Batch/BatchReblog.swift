import Foundation

/// まとめてブーストする投稿と、それぞれの送り方。決まりはdocs/batch-actions.mdの「ブースト」にある。
public struct BatchReblogPlan: Sendable {
    public struct Step: Sendable {
        public internal(set) var status: Status
        /// ブースト済みなので、取り消してから付け直す。Mastodonはブースト済みの投稿をもう一度ブーストしても新しく作らず、選んだ順に並ばないため。
        public var reblogsAgain: Bool
    }

    /// 選んだ順。
    public let steps: [Step]
    /// ブーストできずに飛ばす投稿の数。他人のフォロワー限定の投稿や、個別の投稿。
    public let skippedCount: Int

    /// - Parameter statuses: 選んだ順の投稿。同じ投稿（ブーストなら元の投稿）は、先に選んだほうの順番で1度だけブーストする。
    public init(statuses: [Status], myAccountID: String) {
        let unique = BatchTargets.unique(statuses)
        let reblogged = unique.filter { $0.canBeReblogged(by: myAccountID) }
        steps = reblogged.map { Step(status: $0, reblogsAgain: $0.displayed.reblogged) }
        skippedCount = unique.count - reblogged.count
    }

    /// 付け直す投稿の数。
    public var reblogAgainCount: Int {
        steps.filter(\.reblogsAgain).count
    }
}

/// 選んだ投稿をまとめて扱うときの共通の決まり。
enum BatchTargets {
    /// 同じ投稿（ブーストなら元の投稿）を、先に選んだほうの順番で1度だけ残す。固定した投稿とふだんの行のように、同じ投稿を2つの行で選べるため。
    static func unique(_ statuses: [Status]) -> [Status] {
        var seen: Set<Status.ID> = []
        return statuses.filter { seen.insert($0.displayed.id).inserted }
    }
}

/// 選んだ投稿を、選んだ順にまとめてブーストする。選んだタイムラインを離れても続けるので、画面ではなくセッションに1つ持つ。決まりはdocs/batch-actions.mdの「ブースト」にある。
///
/// 送っている間に次を始めたら、前の分のあとに並べ、1件ずつ最後まで送る。途中で失敗するか中止したら、並べた分も止まる。
/// 中止したあとに次を始めたら、中止した分の送っている途中の投稿を待たずに送る。同じ投稿を送るときだけ、その応答を待つ。
@MainActor
public final class BatchReblog {
    /// 進捗。続けて始めた分も合わせて数える。
    public struct Progress: Equatable, Sendable {
        /// ブーストし終えた投稿の数。
        public let completed: Int
        public let total: Int

        /// 0から1。
        public var fraction: Double { Double(completed) / Double(total) }
    }

    /// ブーストできない投稿があって、そこで止まったこと。
    public struct Failure {
        /// 何件目で失敗したか。失敗のチップと、理由を出すアラートの見出しにする。
        public let title: String
        /// ブーストできなかった投稿。
        public let subject: OperationStatus.Subject
        public let error: any Error
        fileprivate let run: BatchReblogRun
    }

    /// 同じ操作の結果を待っている投稿だったので送らなかった。その結果を待ってから続きを送れば済む。
    private struct Busy: LocalizedError {
        var errorDescription: String? { BatchActionTexts.busy }
    }

    /// 送っている間の進捗。送っていなければnil。
    public private(set) var progress: Progress? {
        didSet {
            guard progress != oldValue else { return }
            onProgressChange?(progress)
        }
    }

    /// `progress`が変わった。
    public var onProgressChange: (@MainActor (Progress?) -> Void)?
    /// ブーストできない投稿があって止まった。中止したあとに次を始めていても、送っている途中だった投稿の失敗を伝える。
    public var onFailure: (@MainActor (Failure) -> Void)?

    private let interactions: StatusInteractions
    private let myAccountID: String
    private let visibility: @MainActor () -> ReblogVisibility
    private let interval: @MainActor () -> Duration
    private let clock: any Clock<Duration>
    private let tasks: TaskScope
    /// 今の分。`isSending`がfalseなら、失敗して続きを待っている。
    private var current: (run: BatchReblogRun, isSending: Bool)?
    /// 始めた順の、まだ終わっていない分。中止した分も、送っている途中の投稿を送り終えるまで残る。
    private var unfinished: [BatchReblogRun] = []

    /// - Parameter interactions: ブーストの付け外しを送り、タイムラインに反映するコンポーネント。1件だけのブーストと同じものを渡す。
    public convenience init(session: AccountSession, interactions: StatusInteractions) {
        self.init(
            interactions: interactions,
            myAccountID: session.credential.accountID,
            visibility: { [settings = session.settings] in settings.reblogVisibility },
            interval: { [tuning = session.tuning] in .seconds(tuning.value(of: TuningCatalog.batchReblogInterval)) },
            clock: session.clock,
            tasks: session.tasks.child()
        )
    }

    init(
        interactions: StatusInteractions,
        myAccountID: String,
        visibility: @escaping @MainActor () -> ReblogVisibility,
        interval: @escaping @MainActor () -> Duration,
        clock: any Clock<Duration>,
        tasks: TaskScope
    ) {
        self.interactions = interactions
        self.myAccountID = myAccountID
        self.visibility = visibility
        self.interval = interval
        self.clock = clock
        self.tasks = tasks
    }

    /// 選んだ順の投稿をブーストする。公開範囲は、始めたときのブーストの公開範囲の設定に従う。
    /// 前の分を送っている間なら、そのあとに並べる。前の分が失敗して止まっていれば、新しい分に替え、前の分の残りは送らない。
    public func start(_ statuses: [Status]) {
        let plan = BatchReblogPlan(statuses: statuses, myAccountID: myAccountID)
        guard !plan.steps.isEmpty, !tasks.isClosed else { return }
        if let current, current.isSending, current.run.append(plan, visibility: visibility()) {
            showProgress(of: current.run)
        } else {
            send(makeRun(plan))
        }
    }

    /// 次の投稿へ進む前に止める。並べた分も送らない。送っている途中の投稿は、送り終えてから止まる。
    public func stop() {
        guard let current, current.isSending else { return }
        current.run.stop()
    }

    /// 失敗した投稿からの続きが残っているか。新しい分に替わったか、続きを送り終えていればfalse。
    public func canResume(_ failure: Failure) -> Bool {
        current?.run === failure.run
    }

    /// 失敗した投稿から、選んだ順に続きを送る。並べた分も送る。続きが残っていないか、もう送っていれば何もしない。
    public func resume(_ failure: Failure) {
        guard let current, current.run === failure.run, !current.isSending, !tasks.isClosed else { return }
        send(current.run)
    }

    private func makeRun(_ plan: BatchReblogPlan) -> BatchReblogRun {
        let run = BatchReblogRun(plan: plan, visibility: visibility(), interval: interval, clock: clock) { [interactions] in
            interactions.mayBeReblogged($0)
        } unreblog: { [interactions] status in
            guard try await interactions.set(.reblog, to: false, on: status) else { throw Busy() }
        } reblog: { [interactions] status, visibility in
            guard try await interactions.set(.reblog, to: true, on: status, reblogVisibility: visibility) else { throw Busy() }
        }
        run.onProgress = { [weak self, weak run] in
            guard let self, let run, current?.run === run else { return }
            showProgress(of: run)
        }
        return run
    }

    private func send(_ run: BatchReblogRun) {
        current = (run, true)
        showProgress(of: run)
        let earlier = unfinished
        unfinished.append(run)
        tasks.run(.action) { [weak self] in
            let outcome = await run.run(after: earlier)
            self?.didEnd(run, outcome)
        }
    }

    private func didEnd(_ run: BatchReblogRun, _ outcome: BatchReblogRun.Outcome) {
        unfinished.removeAll { $0 === run }
        if current?.run === run {
            current = if case .failed = outcome { (run, false) } else { nil }
            progress = nil
        }
        if case .failed(let index, let status, let error) = outcome {
            onFailure?(Failure(title: Notice.batchReblogFailureTitle(index: index), subject: OperationStatus.Subject(status), error: error, run: run))
        }
    }

    private func showProgress(of run: BatchReblogRun) {
        progress = Progress(completed: run.completedCount, total: run.total)
    }
}
