/// ログイン中のアカウント画面一式や開いているプロフィールなど、ライフサイクルを持つオブジェクトが開始した非同期処理の所有者。
///
/// タスクは必ずこのスコープ経由で開始する。完了したタスクは自動的に管理対象から外れ、スコープを閉じると実行中のタスクをすべてキャンセルし、以降は新しいタスクを開始しない。
/// 子スコープは、親スコープを閉じたときと、子スコープを保持するオブジェクトが解放されたときに閉じる。キャンセル対象のリストを手動で管理せず、ログアウトやアカウント切り替え時に漏れなく処理を停止するため。
@MainActor
public final class TaskScope {
    /// 同一キーのタスクが既に実行中の場合の扱い。
    public enum Overlap: Sendable {
        /// 先行タスクをキャンセルして新しく開始する（期限の再待機など）。
        case replacing
        /// 実行中は新しく開始しない（送信完了前に再選択されても同一リクエストを重複送信しないため）。
        case skippingWhileRunning
    }

    /// スコープが閉じられたか。閉じた後は新しいタスクを開始しない。
    public private(set) var isClosed = false
    /// 新しいタスクを開始するか。閉じた後と、`stopAccepting()`を呼んだ後はfalse。
    public private(set) var isAccepting = true

    /// 未完了のタスク数。子スコープの分も含む。キャンセルされたタスクも終了するまでカウントする。
    /// 子スコープの保持元が解放されて子が閉じた後も、子で開始されたタスクは完了するまでカウントする。
    public var runningCount: Int { counter.count }

    private var tasks: [Int: Task<Void, Never>] = [:]
    private var keys: [String: Int] = [:]
    private var nextID = 0
    /// 即時開始したタスクのうち、登録完了前に終了したもの。
    private var finishedBeforeRegistering: Set<Int> = []
    private var children: [WeakScope] = []
    private var closeActions: [@MainActor () -> Void] = []
    /// 未完了タスク数を親スコープまで伝播するカウンタ。各タスクがこれを保持するため、所有者が解放されてもタスク完了時に減算できる。
    private let counter: RunningCounter

    private var liveChildren: [TaskScope] { children.compactMap(\.scope) }

    public init() {
        counter = RunningCounter(parent: nil)
    }

    private init(parent: TaskScope) {
        counter = RunningCounter(parent: parent.counter)
    }

    isolated deinit {
        close()
    }

    /// 通信の目的を`purpose`に指定して`operation`を開始する。新しいタスクを開始しないスコープ（`isAccepting`）なら、開始せずnilを返す。
    /// 指定した目的は内部で送信するリクエストおよび生成するTaskへ引き継がれる（`RequestPurpose`）。内部の一部だけ別の目的で送信する場合は、その箇所で指定し直す。
    @discardableResult
    public func run(_ purpose: RequestPurpose, _ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        start(purpose, operation, immediately: false)
    }

    /// 通信の目的を`purpose`に指定し、呼び出し元で即時実行（`Task.immediate`）として`operation`を開始する。最初の中断ポイントまでは呼び出しから戻る前に同期実行される。
    /// 起動時の読み込みのように、画面構築でメインスレッドが空くのを待たずに通信を開始したいときに使う。新しいタスクを開始しないスコープなら、開始せずnilを返す。
    @discardableResult
    public func runImmediately(_ purpose: RequestPurpose, _ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        start(purpose, operation, immediately: true)
    }

    private func start(_ purpose: RequestPurpose, _ operation: @escaping @MainActor () async -> Void, immediately: Bool) -> Task<Void, Never>? {
        guard isAccepting else { return nil }
        let id = nextID
        nextID += 1
        let counter = counter
        counter.add(1)
        let body: @MainActor () async -> Void = { [weak self] in
            // 実行開始前にスコープが閉じられたり再開始された場合は本体を実行しない（キャンセルフラグだけでは未開始の本体の実行を防げないため）。
            if !Task.isCancelled, self?.isAccepting != false {
                await RequestPurpose.$current.withValue(purpose) {
                    await operation()
                }
            }
            counter.add(-1)
            self?.finish(id)
        }
        // `Task`はMainActor上で生成するため登録完了後に実行が始まるが、`Task.immediate`は登録前に完了することがあるため、既に完了していれば登録しない。
        let task = immediately ? Task.immediate { @MainActor in await body() } : Task { @MainActor in await body() }
        if finishedBeforeRegistering.remove(id) == nil {
            tasks[id] = task
            // 即時開始したタスクの最初の待機までにスコープが閉じられていた場合、close時には未登録だったためここでキャンセルする。
            if isClosed {
                task.cancel()
            }
        }
        return task
    }

    /// キーを付けて、通信の目的を`purpose`に指定して`operation`を開始する。同一キーのタスクが実行中なら`overlap`に従う。開始しなかった場合はnilを返す。
    @discardableResult
    public func run(key: String, _ overlap: Overlap, _ purpose: RequestPurpose, _ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard isAccepting else { return nil }
        if let running = keys[key] {
            switch overlap {
            case .replacing:
                tasks[running]?.cancel()
            case .skippingWhileRunning:
                return nil
            }
        }
        let id = nextID
        guard let task = run(purpose, operation) else { return nil }
        keys[key] = id
        return task
    }

    /// 現在実行中のタスクがすべて完了するまで待機する。待機開始後に追加されたタスクや子スコープのタスクは待たない。
    /// 実行中のタスク内から呼ぶと自分自身の完了を待ってデッドロックするため、スコープの外から呼び出すこと。
    public func waitForRunning() async {
        for task in tasks.values {
            await task.value
        }
    }

    /// `key`のタスクが実行中か。キャンセル済みで終了待ちのタスクは実行中とみなさない。
    public func isRunning(key: String) -> Bool {
        keys[key] != nil
    }

    public func cancel(key: String) {
        guard let id = keys.removeValue(forKey: key) else { return }
        tasks[id]?.cancel()
    }

    /// 子スコープを生成する。親を閉じたとき、または返されたスコープが解放されたときに閉じる。既に親が閉じているか、新しいタスクを開始しなくなっていれば、同じ状態のスコープを返す。
    public func child() -> TaskScope {
        let child = TaskScope(parent: self)
        guard !isClosed else {
            child.close()
            return child
        }
        if !isAccepting { child.stopAccepting() }
        children.removeAll { $0.scope == nil }
        children.append(WeakScope(scope: child))
        return child
    }

    /// スコープを閉じるときに`action`を実行する。Task以外の処理（購読やタイマーなど）をまとめて停止するために使う。既に閉じていれば即座に実行する。
    public func onClose(_ action: @escaping @MainActor () -> Void) {
        guard !isClosed else {
            action()
            return
        }
        closeActions.append(action)
    }

    /// 以降は、このスコープでも子スコープでも、新しいタスクを開始しない。`close()`と違い、実行中のタスクは最後まで実行する。開始したがまだ実行が始まっていないタスクは、本体を実行しない。
    /// ログアウトされて以後の通信が通らないと分かったときに、もう届きかけている応答を捨てずに使うため。
    public func stopAccepting() {
        guard isAccepting else { return }
        isAccepting = false
        for child in liveChildren {
            child.stopAccepting()
        }
    }

    /// 実行中のタスクと子スコープをすべて停止し、以降は新しいタスクを開始しない。
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        isAccepting = false
        keys.removeAll()
        for task in tasks.values {
            task.cancel()
        }
        // 子スコープは取り除かず残す。キャンセルしたタスクが完了するまで`runningCount`に含めるため。
        for child in liveChildren {
            child.close()
        }
        let actions = closeActions
        closeActions.removeAll()
        for action in actions {
            action()
        }
    }

    private func finish(_ id: Int) {
        if tasks.removeValue(forKey: id) == nil {
            finishedBeforeRegistering.insert(id)
        }
        if let key = keys.first(where: { $0.value == id })?.key {
            keys[key] = nil
        }
    }
}

/// 未完了タスク数のカウンタ。親スコープのカウントにも加算する。
@MainActor
private final class RunningCounter {
    private(set) var count = 0
    private let parent: RunningCounter?

    init(parent: RunningCounter?) {
        self.parent = parent
    }

    func add(_ change: Int) {
        count += change
        parent?.add(change)
    }
}

private struct WeakScope {
    weak var scope: TaskScope?
}

/// セッションに所属するオブジェクト（各タイムライン、開いた画面、投稿欄など）。`TaskScope`を直接保持せず、所有者の`TaskScope`上で処理を開始する型が準拠する。
/// このプロトコルに準拠した型と`TaskScope`を持つ型の中で開始する処理が、所有者の子スコープで実行されることを`Tools/SciaLint`の`session_task_outside_scope`が検証する。
public protocol SessionOwned: AnyObject {}
