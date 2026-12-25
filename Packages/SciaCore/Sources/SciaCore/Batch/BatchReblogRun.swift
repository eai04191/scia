import Observation

/// 選んだ投稿を、選んだ順に1件ずつブーストする。サーバーの応答を待ってから次へ進み、1件ごとに間隔をあける。
/// 失敗したらそこで止め、もう一度`run(after:)`を呼ぶと、失敗した投稿から続ける。
@MainActor
@Observable
final class BatchReblogRun {
    enum Outcome {
        /// 全部ブーストした。
        case finished
        /// `stop()`で止めた。済んだ分はそのまま残す。
        case stopped
        /// `index`番目（0から数える）の投稿で失敗した。
        case failed(index: Int, Status, any Error)
    }

    private struct Item {
        var step: BatchReblogPlan.Step
        /// 始めたときの設定で決めるので、続けて始めた分とは違うことがある。
        let visibility: ReblogVisibility
    }

    /// 済んだ投稿の数。次に送るのは`items[completedCount]`。
    private(set) var completedCount = 0
    var total: Int { items.count }
    /// 送っている途中の投稿（ブーストなら元の投稿）のID。取り消してから付け直す投稿では、付け直し終えるまで。
    private(set) var sendingID: Status.ID?
    /// 済んだ数が変わった。
    var onProgress: (@MainActor () -> Void)?

    private var items: [Item]
    private let interval: @MainActor () -> Duration
    private let clock: any Clock<Duration>
    private let unreblog: @MainActor (Status) async throws -> Void
    private let reblog: @MainActor (Status, ReblogVisibility) async throws -> Void
    private let isReblogged: @MainActor (Status) -> Bool
    private var isStopRequested = false
    /// 次の投稿を送る前の待ち。`stop()`でやめる。
    private(set) var waiting: Task<Void, any Error>?

    /// 取り消した直後のブーストを断られたあと、再送するまで待つ長さ。使い切ったら失敗にする。
    private static let removalRetryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8)]

    /// - Parameters:
    ///   - interval: 1件ごとにあける間隔。ほかのサーバーは、ブーストを秒までの日時で並べるため。
    ///   - isReblogged: 送る直前に、投稿がブースト済みかを確かめる。選んでから送るまでの間に、ほかのタイムラインでブーストしていることがあるため。
    ///     ブースト済みなら、取り消してから付け直す。
    ///   - unreblog: ブーストを取り消す。受け付けたら戻る。
    ///   - reblog: ブーストする。受け付けたら戻る。
    init(
        plan: BatchReblogPlan,
        visibility: ReblogVisibility,
        interval: @escaping @MainActor () -> Duration,
        clock: any Clock<Duration>,
        isReblogged: @escaping @MainActor (Status) -> Bool,
        unreblog: @escaping @MainActor (Status) async throws -> Void,
        reblog: @escaping @MainActor (Status, ReblogVisibility) async throws -> Void
    ) {
        items = plan.steps.map { Item(step: $0, visibility: visibility) }
        self.interval = interval
        self.clock = clock
        self.isReblogged = isReblogged
        self.unreblog = unreblog
        self.reblog = reblog
    }

    /// 残りのあとに並べる。
    /// - Returns: 並べたか。止めるように求めたあとか、全部送り終えていれば、並べても送らないのでfalseを返す。
    func append(_ plan: BatchReblogPlan, visibility: ReblogVisibility) -> Bool {
        guard !isStopRequested, completedCount < items.count else { return false }
        items += plan.steps.map { Item(step: $0, visibility: visibility) }
        return true
    }

    /// 残りを選んだ順に送る。最初の1件は待たずに送り、そのあとは1件ごとに間隔をあける。
    /// 止められるのは投稿と投稿の間だけにする。取り消してから付け直す途中で止めると、取り消したまま残るため。
    /// 呼んだタスクが取り消されたら（ログアウトやアカウントの切り替えでセッションを閉じたときなど）、送る前の待ちもやめて止める。
    /// - Parameter earlier: 先に始めた、まだ終わっていない分。同じ投稿を送っている間は、送り終えるのを待ってから送る。
    func run(after earlier: [BatchReblogRun] = []) async -> Outcome {
        defer { isStopRequested = false }
        var isFirst = true
        while completedCount < items.count {
            if !isFirst {
                await wait { [clock, interval = interval()] in try await clock.sleep(for: interval) }
            }
            let index = completedCount
            let (step, visibility) = (items[index].step, items[index].visibility)
            let id = step.status.displayed.id
            if earlier.contains(where: { $0.sendingID == id }) {
                await wait {
                    for await isSending in Observations({ earlier.contains { $0.sendingID == id } }) where !isSending { return }
                }
            }
            guard !isStopRequested, !Task.isCancelled else { return .stopped }
            isFirst = false
            sendingID = id
            defer { sendingID = nil }
            do {
                if step.reblogsAgain || isReblogged(step.status) {
                    try await unreblog(step.status)
                    // 続きから送るときは、取り消し済みなので付けるだけにする。付けるときは、取り消したあとの状態から送る。
                    let unreblogged = step.status.displayed.settingReblogged(false)
                    items[index].step = BatchReblogPlan.Step(status: unreblogged, reblogsAgain: false)
                    try await reblogAfterUnreblog(unreblogged, visibility)
                } else {
                    try await reblog(step.status, visibility)
                }
            } catch {
                return .failed(index: index, items[index].step.status, error)
            }
            completedCount += 1
            onProgress?()
        }
        return .finished
    }

    /// `operation`が終わるまで待つ。`stop()`で止めるか、呼んだタスクが取り消されたら、途中でやめる。
    private func wait(for operation: @escaping @MainActor () async throws -> Void) async {
        guard !isStopRequested else { return }
        let wait = Task { try await operation() }
        waiting = wait
        await withTaskCancellationHandler {
            _ = try? await wait.value
        } onCancel: {
            wait.cancel()
        }
        waiting = nil
    }

    /// 取り消した直後のブーストを、サーバーが取り消したブーストを消し終えるまで、間をおいて再送する。
    /// Mastodonは取り消しを受け付けても、ブーストをバックグラウンド処理で後から消し、消し終えるまでは「既にブーストされています」の422で断る。
    /// ブーストは再送しても結果が変わらないので、自動で再送してよい。
    private func reblogAfterUnreblog(_ status: Status, _ visibility: ReblogVisibility) async throws {
        var delays = Self.removalRetryDelays[...]
        while true {
            do {
                try await reblog(status, visibility)
                return
            } catch let error as MastodonAPIError where error.statusCode == 422 {
                guard let delay = delays.popFirst() else { throw error }
                try await clock.sleep(for: delay)
            }
        }
    }

    /// 次の投稿へ進む前に止める。送っている途中の投稿は、送り終えてから止まる。
    func stop() {
        isStopRequested = true
        waiting?.cancel()
    }
}
