public import Observation

/// 開いたときに1度読んで出す画面の、中身と読み込みの状態。編集履歴、APIの応答、クラッシュの報告のように、続きも再読み込みもない画面で使う。
///
/// 画面を開いたら`startIfNeeded()`を呼び、`state`のとおりに描く。画面と一緒に手放せば、読むのをやめる。
@MainActor
@Observable
public final class ContentLoader<Value> {
    public enum State {
        case loading
        case loaded(Value)
        /// 読めなかった。理由と、`retry()`を呼ぶボタンを出す。
        case failed(ErrorPresentation)
    }

    public private(set) var state = State.loading {
        didSet { onChange?() }
    }
    /// `state`が変わるたびに呼ぶ。値を追って描く画面では使わなくてよい。
    @ObservationIgnored public var onChange: (() -> Void)?

    private var hasStarted = false
    private let load: @MainActor () async throws -> Value
    private let tasks = TaskScope()

    /// - Parameter load: 中身を読む。通信の目的は使う人の操作（`.action`）になる。
    public init(_ load: @escaping @MainActor () async throws -> Value) {
        self.load = load
    }

    /// 画面を開くときに呼ぶ。まだ始めていなければ読み始める。何度呼んでもよい。
    public func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        read()
    }

    /// 「再試行」を選択したときに呼ぶ。読めなかったままなら、読み込み中に戻して読む。
    public func retry() {
        guard case .failed = state else { return }
        state = .loading
        read()
    }

    private func read() {
        tasks.run(.action) { [weak self, load] in
            let read: State
            do {
                read = .loaded(try await load())
            } catch {
                read = .failed(ErrorPresentation(error))
            }
            self?.state = read
        }
    }
}
