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

    /// 先に頼まれた読み込みが全部終わってから、`load`を始める。スコープが閉じていれば、頼まずnilを返す。
    /// - Parameter key: 付けると、同じキーの読み込みが終わるまでは、重ねて頼まずnilを返す。
    @discardableResult
    func add(key: String? = nil, _ purpose: RequestPurpose, _ load: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        let previous = last
        let body: @MainActor () async -> Void = {
            await previous?.value
            // 待っている間に閉じられたら、始めない。
            guard !Task.isCancelled else { return }
            await load()
        }
        let added = if let key { tasks.run(key: key, .skippingWhileRunning, purpose, body) } else { tasks.run(purpose, body) }
        guard let added else { return nil }
        last = added
        return added
    }
}
