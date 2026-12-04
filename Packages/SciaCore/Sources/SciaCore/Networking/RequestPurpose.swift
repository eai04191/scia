import os

/// リクエストを、ユーザーが結果を待っているかで分けた目的（docs/network.md）。
///
/// レート制限で止められている間は、操作以外の通信（自動通信）を控える。高画質化（enhancement）とプリフェッチの通信は、回線種別によっても制御する。
/// task-localなので、`RequestPurpose.$current.withValue(.display) { ... }`の中で作ったTaskにも引き継がれる。
/// 指定せずに送れる既定値は持たない。セッションの所有者（`TaskScope`）で始める処理は開始時に目的を指定させ、
/// それ以外の経路で指定せずに送ろうとした通信は、送信せず`UndeclaredRequestPurpose`で失敗させる。
/// enhancementとプリフェッチの目的は、回線と設定から`NetworkUsePolicy`が生成する。呼び出し側で直接作らない。
public enum RequestPurpose: Equatable, Sendable {
    /// ユーザー操作による通信。投稿、ビューアを開く、共有と保存、pull to refreshなど。
    case action
    /// タイムライン行の描画や、タイムラインを最新に保つための通信。再接続、ポーリング、入力補完、既読位置の保存、行に描画する画像など。
    case display
    /// 代替手段があり、送信しなくても表示が欠けない通信。タイムラインのサムネイルの元画像や、動画の最初のフレームなど。
    /// - Parameter onExpensiveNetwork: モバイル通信などでも送るか。
    case enhancement(onExpensiveNetwork: Bool)
    /// まだ画面に出ていないものを、開いたときに待たせないために読む通信。Wi-Fiでだけ送る。
    case prefetch

    /// 現在の処理で指定されている目的。未指定ならnil。
    @TaskLocal public static var current: RequestPurpose?

    /// 現在の処理で指定されている目的を返す。未指定の場合は送信せず`UndeclaredRequestPurpose`をスローする。
    /// 指定し忘れた通信を、ユーザー操作として暗黙に送らないため。
    static func declared() throws -> RequestPurpose {
        guard let current else {
            logger.fault("request without declared purpose")
            throw UndeclaredRequestPurpose()
        }
        return current
    }

    private static let logger = SciaLog.logger(category: "network")

    /// レート制限で止められている間に控える通信か。
    public var isAutomatic: Bool {
        self != .action
    }

    /// 送ってよい回線。読み込みを待ち合わせるときは、これが同じ処理とだけ合流する。
    /// 制限の厳しい処理にOSが断った失敗を、制限のない処理に引き継がないため。
    public var networkAccess: NetworkAccess {
        switch self {
        case .action, .display: NetworkAccess(expensive: true, constrained: true)
        case .enhancement(let onExpensiveNetwork): NetworkAccess(expensive: onExpensiveNetwork, constrained: false)
        case .prefetch: NetworkAccess(expensive: false, constrained: false)
        }
    }

    /// モバイル通信などでも送ってよいか。`URLRequest.allowsExpensiveNetworkAccess`に付ける。
    var allowsExpensiveNetworkAccess: Bool { networkAccess.expensive }
    /// 低データモードでも送ってよいか。`URLRequest.allowsConstrainedNetworkAccess`に付ける。
    var allowsConstrainedNetworkAccess: Bool { networkAccess.constrained }
}

/// 目的を指定せずに通信を送ろうとしたエラー。実装上の不備なので、待っても回復しない恒久エラーとする（`HTTPFailure.permanent`）。
public struct UndeclaredRequestPurpose: Error, Equatable, Sendable {
    public init() {}
}

/// 目的ごとの、送信可能な回線条件。
public struct NetworkAccess: Hashable, Sendable {
    /// モバイル通信や、インターネット共有のように通信量に限りのある回線。
    public let expensive: Bool
    /// 低データモード。
    public let constrained: Bool
}

/// 通信を行わない処理に付けるマーカー。`Task(.withoutRequests) { ... }`と記述し、目的を指定し忘れた処理と区別する。
public enum WithoutRequests: Sendable {
    case withoutRequests
}

extension Task where Failure == Never {
    /// 通信の目的として`purpose`を指定して`operation`を開始する。所有者（`TaskScope`）を通らずに始める処理は、素の`Task`ではなくこれで始める（`make lint`の`task_without_request_purpose`で検査する）。
    @discardableResult
    public init(_ purpose: RequestPurpose, operation: @escaping @MainActor () async -> Success) {
        self.init { @MainActor in
            await RequestPurpose.$current.withValue(purpose) {
                await operation()
            }
        }
    }

    /// 通信を行わない`operation`を開始する。呼び出し元で指定されていた目的も引き継がない。内部で通信を送ると、目的未指定として失敗する。
    /// - Parameter priority: バックグラウンドで実行する処理（絵文字ピッカーのサムネイル生成など）は、`.background`を渡す。
    @discardableResult
    public init(_: WithoutRequests, priority: TaskPriority? = nil, operation: @escaping @MainActor () async -> Success) {
        self.init(priority: priority) { @MainActor in
            await RequestPurpose.$current.withValue(nil) {
                await operation()
            }
        }
    }
}

extension Task where Failure == any Error {
    /// 通信を行わない`operation`を、呼び出し元で今すぐ開始する（`Task.immediate`）。呼び出し元の目的も引き継がない。
    /// クリップボードの中身のように、待つ間に読めなくなるものを読むのに使う。
    @discardableResult
    public static func immediate(_: WithoutRequests, operation: @escaping @MainActor () async throws -> Success) -> Task {
        Task.immediate { @MainActor in
            try await RequestPurpose.$current.withValue(nil) {
                try await operation()
            }
        }
    }
}
