/// ログインしているアカウントの画面一式や、開いているプロフィールのように、寿命のあるものが始めた処理の持ち主。
///
/// 処理はここを通して始める。終わった処理は自分で外れ、閉じると走っている処理を全部取り消し、閉じたあとは何も始めない。
/// 子の持ち主は、親を閉じたときと、子を持つものが捨てられたときに閉じる。止める処理のリストを手で並べて保たずに、ログアウトやアカウントの切り替えで漏れなく止めるため。
@MainActor
public final class TaskScope {
    /// 同じ名前の処理がもう走っているときの扱い。
    public enum Overlap: Sendable {
        /// 前のものを取り消して始め直す。期限を待ち直すときなど。
        case replacing
        /// 走っている間は始めない。送り終える前に選択し直されても、同じ要求を重ねて送らないため。
        case skippingWhileRunning
    }

    /// 閉じたか。閉じたあとは何も始めない。
    public private(set) var isClosed = false

    /// 走り終えていない処理の数。子の持ち主の分も含める。取り消した処理も、走り終えるまで数える。
    /// 子を持つものが捨てられて子が閉じたあとも、子で始めた処理は走り終えるまで数える。
    public var runningCount: Int { counter.count }

    private var tasks: [Int: Task<Void, Never>] = [:]
    private var keys: [String: Int] = [:]
    private var nextID = 0
    /// すぐ始めた処理のうち、登録する前に走り終えたもの。
    private var finishedBeforeRegistering: Set<Int> = []
    private var children: [WeakScope] = []
    private var closeActions: [@MainActor () -> Void] = []
    /// 走り終えていない処理の数を、親の持ち主まで届ける。処理はこれを持つので、持ち主が捨てられても走り終えたときに減らせる。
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

    /// `operation`を、通信の目的を`purpose`と名乗って始める。閉じていれば始めずにnilを返す。
    /// 目的は、中で送る通信と、中で作るTaskに引き継がれる（`RequestPurpose`）。中の一部だけ違う目的で送るときは、そこで名乗り直す。
    @discardableResult
    public func run(_ purpose: RequestPurpose, _ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        start(purpose, operation, immediately: false)
    }

    /// `operation`を、通信の目的を`purpose`と名乗って、呼んだところで始める（`Task.immediate`）。最初に待つところまでは、戻る前に走る。
    /// 起動したときの読み込みのように、画面を組み立ててメインスレッドが空くのを待たずに通信を始めたいときに使う。閉じていれば始めずにnilを返す。
    @discardableResult
    public func runImmediately(_ purpose: RequestPurpose, _ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        start(purpose, operation, immediately: true)
    }

    private func start(_ purpose: RequestPurpose, _ operation: @escaping @MainActor () async -> Void, immediately: Bool) -> Task<Void, Never>? {
        guard !isClosed else { return nil }
        let id = nextID
        nextID += 1
        let counter = counter
        counter.add(1)
        let body: @MainActor () async -> Void = { [weak self] in
            // 走り出す前に閉じたり始め直したりしたら、中身を動かさない。取り消しだけでは、まだ始まっていない中身は止まらないため。
            if !Task.isCancelled {
                await RequestPurpose.$current.withValue(purpose) {
                    await operation()
                }
            }
            counter.add(-1)
            self?.finish(id)
        }
        // `Task`はメインアクターで作るので、中身は登録を終えてから走る。`Task.immediate`は登録する前に走り終えることがあるので、走り終えていたら登録しない。
        let task = immediately ? Task.immediate { @MainActor in await body() } : Task { @MainActor in await body() }
        if finishedBeforeRegistering.remove(id) == nil {
            tasks[id] = task
            // すぐ始めた処理が、最初に待つまでに持ち主を閉じていたら、閉じたときには登録していなかったので、ここで取り消す。
            if isClosed {
                task.cancel()
            }
        }
        return task
    }

    /// 名前を付けて、`operation`を通信の目的を`purpose`と名乗って始める。同じ名前の処理が走っていれば、`overlap`に従う。始めなかったらnilを返す。
    @discardableResult
    public func run(key: String, _ overlap: Overlap, _ purpose: RequestPurpose, _ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard !isClosed else { return nil }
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

    /// 今走っている処理が全部終わるまで待つ。待ち始めたあとに始めた処理は待たない。子の持ち主の処理も待たない。
    /// 走っている処理の中から呼ぶと、自分の終わりを待って止まるので、持ち主の外から呼ぶ。
    public func waitForRunning() async {
        for task in tasks.values {
            await task.value
        }
    }

    /// `key`の処理が走っているか。取り消されて走り終えていないものは、走っているとみなさない。
    public func isRunning(key: String) -> Bool {
        keys[key] != nil
    }

    public func cancel(key: String) {
        guard let id = keys.removeValue(forKey: key) else { return }
        tasks[id]?.cancel()
    }

    /// 子の持ち主を作る。親を閉じたとき、または返したものを手放したときに閉じる。閉じていれば、閉じたものを返す。
    public func child() -> TaskScope {
        let child = TaskScope(parent: self)
        guard !isClosed else {
            child.close()
            return child
        }
        children.removeAll { $0.scope == nil }
        children.append(WeakScope(scope: child))
        return child
    }

    /// 閉じるときに`action`を呼ぶ。Taskでない処理（購読やタイマーなど）を、閉じたときに一緒に止めるのに使う。閉じていればすぐ呼ぶ。
    public func onClose(_ action: @escaping @MainActor () -> Void) {
        guard !isClosed else {
            action()
            return
        }
        closeActions.append(action)
    }

    /// 走っている処理と子の持ち主を全部止め、以後は何も始めない。
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        keys.removeAll()
        for task in tasks.values {
            task.cancel()
        }
        // 子は外さずに残す。取り消した処理が走り終えるまで、`runningCount`に数えるため。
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

/// 走り終えていない処理の数。親の数にも足す。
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

/// セッションの持ち物（各タイムライン、開いた画面、投稿欄）。`TaskScope`を直接持たずに、持ち主の`TaskScope`で処理を始める型が宣言する。
/// この型と`TaskScope`を持つ型の中で始める処理は、持ち主の子で始めることを`Tools/SciaLint`の`session_task_outside_scope`が確かめる。
public protocol SessionOwned: AnyObject {}
