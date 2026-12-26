import os

/// ステータスバーに流す通知のうち、いま出す1件を決める。待っている通知の列、1件を出しておく時間、次へ送る時機を受け持ち、流せなくなったら待っている分ごと捨てる。
///
/// 描くこと、動かすこと、OSのステータスバーを隠して戻すことは画面が行う。決まりはdocs/status-bar-ticker.mdの「流し方」にある。
@MainActor
public final class StatusBarTickerModel {
    /// 出している間に、まだ流せるかを見る間隔。
    private static let checkInterval = Duration.milliseconds(200)

    /// いま出している1件。出していなければnil。
    public var item: StatusBarTickerItem? { showing?.item }
    /// 出す1件が替わったときに呼ぶ。nilなら消す。待っている通知があれば、間にnilを挟まずに次の1件を渡す。
    public var onChange: ((StatusBarTickerItem?) -> Void)?
    /// 拡大表示で読んでいる途中か。その間は、出しておく時間が過ぎても次へ送らず、消さない。拡大表示のない画面では入れなくてよい。
    public var isHeld: () -> Bool = { false }
    /// 1件を消したあと、隠していたOSのステータスバーが戻る途中か。その間に届いた通知は、戻り終えてfalseになったときに出す。
    /// ステータスバーを隠さない画面では入れなくてよい。
    public var isStatusBarReturning = false {
        didSet {
            guard oldValue, !isStatusBarReturning else { return }
            advance()
        }
    }

    private let canShow: () -> Bool
    private let tuning: TuningStore
    private let clock: any Clock<Duration>
    private var queue: StatusBarTickerQueue<StatusBarTickerItem>
    /// いま出している1件と、出してからの時間。
    private var showing: (item: StatusBarTickerItem, elapsed: @Sendable () -> Duration)?
    private var advancing: Task<Void, Never>?
    private let logger = SciaLog.logger(category: "statusBarTicker")

    /// - Parameter canShow: いま流せるか。設定でオフにしている間、通知タブを見ている間、画面全体を覆う画面を出している間などはfalseを返す。
    public init(tuning: TuningStore, clock: any Clock<Duration> = SystemTime.clock, canShow: @escaping () -> Bool) {
        self.canShow = canShow
        self.tuning = tuning
        self.clock = clock
        queue = StatusBarTickerQueue(timing: TuningCatalog.statusBarTickerTiming(in: tuning))
    }

    /// 届いた通知を流す。流せない間に届いたものは捨てる。
    /// - Parameter verdict: 通知の投稿に当てたサーバーのフィルターの判定。
    public func receive(_ notification: MastodonNotification, verdict: FilterVerdict) {
        guard let item = StatusBarTickerItem(notification, verdict: verdict) else { return }
        receive(item)
    }

    public func receive(_ item: StatusBarTickerItem) {
        guard canShow() else { return }
        queue.timing = TuningCatalog.statusBarTickerTiming(in: tuning)
        queue.enqueue(item)
        if showing != nil {
            // 待っている数が増えたので、いまの1件を出しておく時間を決め直す。
            scheduleAdvance()
        } else if !isStatusBarReturning {
            advance()
        }
    }

    /// 流せるかが変わりうる操作（タブの切り替えなど）のあとに呼ぶ。流せなくなっていれば、待っている分ごと捨てて消す。
    /// 出している間は間隔をおいて自分でも見るので、すぐに消したい操作でだけ呼べばよい。
    public func reevaluate() {
        guard showing != nil, !canShow() else { return }
        clear()
    }

    /// 待っている通知を捨て、出している1件を消す。
    public func clear() {
        queue.removeAll()
        advancing?.cancel()
        advancing = nil
        guard showing != nil else { return }
        showing = nil
        onChange?(nil)
    }

    private func advance() {
        guard canShow(), let next = queue.next() else {
            clear()
            return
        }
        logger.info("show kind=\(next.kind.rawValue, privacy: .public) waiting=\(self.queue.waiting.count, privacy: .public)")
        showing = (next, stopwatch(on: clock))
        onChange?(next)
        scheduleAdvance()
    }

    private func scheduleAdvance() {
        guard let elapsed = showing?.elapsed else { return }
        advancing?.cancel()
        let duration = Duration.seconds(queue.displayDuration)
        let clock = clock
        advancing = Task(.withoutRequests) { [weak self] in
            // ビューアを開くなど、流せなくなる操作は多い。それぞれから伝えさせず、出している間だけ見る。
            while true {
                let remaining = duration - elapsed()
                if remaining <= .zero, self?.isHeld() != true { break }
                try? await clock.sleep(for: remaining > .zero ? min(Self.checkInterval, remaining) : Self.checkInterval)
                guard !Task.isCancelled, let self else { return }
                guard canShow() else {
                    clear()
                    return
                }
            }
            self?.advance()
        }
    }
}
