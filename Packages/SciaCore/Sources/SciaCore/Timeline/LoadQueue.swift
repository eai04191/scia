/// 一覧の読み込みを、頼まれた順に1つずつ走らせる。
///
/// 一覧のストアは、読んでいる途中に重ねて頼まれた分を、読まずに捨てる。ここへ頼めば、前の読み込みが終わってから始まるので、途中で頼まれた分も読まれる。
/// 続きの位置は前の読み込みで変わるので、頼むときではなく、始まってから取る。
/// 同じスコープで走っているほかの処理（保留中の通知の受け入れやリストのメンバーの変更を送る処理）は待たない。
@MainActor
final class LoadQueue {
    private let tasks: TaskScope
    private var last: Task<Void, Never>?

    init(tasks: TaskScope) {
        self.tasks = tasks
    }

    /// 先に頼まれた読み込みが全部終わってから、`load`を始める。スコープが新しい処理を始めなければ、頼まずnilを返す。待っている間にそうなったら、始めずに終わる。
    /// - Parameter key: 付けると、同じキーの読み込みが終わるまでは、重ねて頼まずnilを返す。
    @discardableResult
    func add(key: String? = nil, _ purpose: RequestPurpose, _ load: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        let previous = last
        let body: @MainActor () async -> Void = { [weak tasks] in
            await previous?.value
            guard !Task.isCancelled, tasks?.isAccepting != false else { return }
            await load()
        }
        let added = if let key { tasks.run(key: key, .skippingWhileRunning, purpose, body) } else { tasks.run(purpose, body) }
        guard let added else { return nil }
        last = added
        return added
    }

    /// 順番を待って`load`を走らせ、終わったら`finish`を呼んで、そのまま戻る。次の読み込みは`finish`のあとに始まる。
    /// pull to refreshは、読んだものを`finish`で並べる。`load`の中で並べると、並べてから更新コントロールを閉じるまでに間が空く。戻ってから並べると、次の読み込みが先に始まり、並べられた画面が頼んだ続きを読まないことがある。
    func run(_ purpose: RequestPurpose, _ load: @escaping @MainActor () async -> Void, beforeNext finish: () -> Void) async {
        let loading = add(purpose, load)
        let (untilFinished, finished) = AsyncStream.makeStream(of: Void.self)
        last = Task(.withoutRequests) { for await _ in untilFinished {} }
        await loading?.value
        finish()
        finished.finish()
    }

    /// 頼まれている読み込みが全部終わるまで待つ。待っている間に頼まれた分は待たない。
    func wait() async {
        await last?.value
    }
}
