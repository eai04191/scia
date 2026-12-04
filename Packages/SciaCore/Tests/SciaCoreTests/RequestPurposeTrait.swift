import SciaCore
import Testing

/// テストの本文から送る通信の目的を指定するトレイト。クライアントやストアのように、自身で目的を指定しない層を直接呼ぶテストに付ける。
/// 目的を自身で指定する型（モデル、`StatusRefresher`、`XPostStore`など）を検証するテストには付けない。指定漏れを見逃すおそれがあるため。
struct RequestPurposeTrait: SuiteTrait, TestTrait, TestScoping {
    let purpose: RequestPurpose

    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await RequestPurpose.$current.withValue(purpose) {
            try await function()
        }
    }
}

extension Trait where Self == RequestPurposeTrait {
    /// テストの本文から送る通信に、`purpose`を指定して送信する。
    static func requestPurpose(_ purpose: RequestPurpose) -> Self {
        RequestPurposeTrait(purpose: purpose)
    }
}
