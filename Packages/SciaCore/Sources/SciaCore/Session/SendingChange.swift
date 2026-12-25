/// 送り始めた、使う人が選んだ変更。`TaskScope`の`startSending`で始め、`value()`で結果を待つ。
@MainActor
struct SendingChange<Value: Sendable> {
    fileprivate final class Outcome {
        /// 送り始める前に止まったら、nilのままになる。
        var result: Result<Value, any Error>?
    }

    /// 送り終えるまでの処理。次の変更を、この変更の応答が届いてから送るのに使う。
    let task: Task<Void, Never>
    fileprivate let outcome: Outcome
    fileprivate let scope: TaskScope
    fileprivate let closedReason: any Error

    /// 結果を待つ。待っている側の`Task`が止まっても、送り始めた変更は最後まで送る。
    func value() async throws -> Value {
        await task.value
        switch outcome.result {
        case .success(let value): return value
        case .failure(let error) where !scope.isClosed: throw error
        case .failure, nil: throw closedReason
        }
    }
}

extension TaskScope {
    /// 使う人が選んだ変更を送り始める。頼んだ側の`Task`ではなくこの所有者の中で送るので、頼んだ画面が閉じても最後まで送る。
    /// - Parameter closedReason: 所有者が閉じたあとに送ろうとしたときと、送っている途中に閉じたときの、失敗の理由。
    func startSending<Value: Sendable>(closedReason: any Error, _ operation: @escaping @MainActor () async throws -> Value) throws -> SendingChange<Value> {
        let outcome = SendingChange<Value>.Outcome()
        guard let task = run(.action, { outcome.result = await Result { try await operation() } }) else { throw closedReason }
        return SendingChange(task: task, outcome: outcome, scope: self, closedReason: closedReason)
    }

    /// キーを付けて送り始める。同じキーの変更の応答を待っている間は、重ねて送らずにnilを返す。
    func startSending<Value: Sendable>(key: String, closedReason: any Error, _ operation: @escaping @MainActor () async throws -> Value) throws -> SendingChange<Value>? {
        guard !isClosed else { throw closedReason }
        let outcome = SendingChange<Value>.Outcome()
        let task = run(key: key, .skippingWhileRunning, .action) { outcome.result = await Result { try await operation() } }
        return task.map { SendingChange(task: $0, outcome: outcome, scope: self, closedReason: closedReason) }
    }
}
