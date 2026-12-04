public import Foundation

/// ストリーミング切断中の投稿や通知を取得する補完処理の直近の状態。タイムラインをpull to refreshしたときに表示する。
/// ストリーミングに接続していても、補完が完了するまでは新着が表示されないため、ストリーミングの状態とは別に保持する。
public struct CatchUpStatus: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        /// 待機中。初回読み込み前、または直近の補完が完了した状態。
        case idle
        /// 補完中。総ページ数はサーバーから返らないため、読み込み済みの件数のみを保持する。
        case loading(readCount: Int)
        /// サーバーがホームタイムラインを再生成中のため結果が揃っておらず、時間をおいて再読み込みする状態。
        case regenerating
        /// レート制限によりサーバーから制限され、自動リクエストを一時停止している状態。解除後に再読み込みする。
        case paused(until: Date)
        /// 直近の補完に失敗した状態。次回接続時などに、同じ基準位置から再読み込みする。
        case failed(ErrorPresentation)
    }

    public private(set) var phase: Phase = .idle
    /// 最新位置まで読み込み終えた時刻。初回読み込みも含むが、再生成中で結果が揃っていなかった読み込みは含めない。
    public private(set) var lastLoadedAt: Date?
    /// 補完を開始するたびにインクリメントされる試行番号。補完中に次の補完が要求されても、現在の補完が継続して読み込むため進めない。
    public private(set) var attempt = 0

    public init() {}

    /// 補完中に次の補完が要求されても、ストアは現在の補完処理で継続して読み込むため、件数はそのまま加算する。
    public mutating func begin() {
        if case .loading = phase { return }
        attempt += 1
        phase = .loading(readCount: 0)
    }

    /// 補完中に読み込み済み件数を更新する。補完中でなければ何もしない。
    public mutating func progress(readCount: Int) {
        guard case .loading = phase else { return }
        phase = .loading(readCount: readCount)
    }

    /// - Parameter isRegenerating: サーバーがホームを再生成中で、結果が揃っていなかったかどうか。
    public mutating func finish(at date: Date, isRegenerating: Bool = false) {
        if isRegenerating {
            phase = .regenerating
        } else {
            phase = .idle
            lastLoadedAt = date
        }
    }

    /// `attempt`番目の補完が終わったあと、自動リクエストが一時停止中と判明した場合に一時停止状態へ遷移させる。
    /// 補完自体が429や503で制限された場合、一時停止によるエラーではないため通常は失敗扱いになる。
    /// 2ページ目以降で制限された場合は、取得できた分まで反映して残りをギャップにする（最新側は取得済みのため`lastLoadedAt`はそのまま）。どちらも制限解除後に再読み込みする。
    /// 一時停止中かどうかは完了後に確認するため、その間に次の補完が始まっていた場合は新しい状態を上書きしない。
    public mutating func pause(after attempt: Int, until: Date) {
        guard attempt == self.attempt else { return }
        switch phase {
        case .idle, .failed:
            phase = .paused(until: until)
        case .loading, .regenerating, .paused:
            break
        }
    }

    /// キャンセルはエラーとして表示しない。画面側の処理中断によるものであり、取得失敗ではないため。
    public mutating func fail(_ error: any Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            phase = .idle
        } else if let paused = error as? AutomaticRequestsPaused {
            phase = .paused(until: paused.until)
        } else {
            phase = .failed(ErrorPresentation(error))
        }
    }
}
