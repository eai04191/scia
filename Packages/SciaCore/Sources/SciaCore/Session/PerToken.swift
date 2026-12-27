/// 1つのアクセストークンの間だけ使い回すもの。使うたびに今のトークンと比べ、ログインし直して替わっていたら作り直す。
@MainActor
final class PerToken<Value> {
    private let accessToken: @MainActor () -> String?
    private let make: @MainActor (_ previous: Value?) -> Value
    private var made: (token: String?, value: Value)?

    /// - Parameters:
    ///   - accessToken: 今のアクセストークン。ログアウトしていればnil。
    ///   - make: 最初に使うときと、ログインし直したあとに使うときに作る。作り直すときは、前のものを受け取る。
    init(accessToken: @escaping @MainActor () -> String?, make: @escaping @MainActor (_ previous: Value?) -> Value) {
        self.accessToken = accessToken
        self.make = make
    }

    /// 今のトークンのもの。なければ作る。ログアウトしていれば、最後に使ったもの。
    var current: Value {
        if let existing { return existing }
        let value = make(made?.value)
        made = (latestToken, value)
        return value
    }

    /// 今のトークンで、すでに作ったもの。なければnil。
    var existing: Value? {
        guard let made, made.token == latestToken else { return nil }
        return made.value
    }

    private var latestToken: String? { accessToken() ?? made?.token }

    /// 今のトークンのもので読み、結果を返す。読んでいる間にログインし直されたら、結果も失敗も使わず、新しいトークンのもので読む。
    func reading<Output>(_ read: @MainActor (Value) async throws -> Output) async rethrows -> Output {
        while true {
            let value = current
            let token = latestToken
            do {
                let output = try await read(value)
                if token == latestToken { return output }
            } catch {
                if token == latestToken { throw error }
            }
        }
    }
}
