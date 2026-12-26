import SciaTesting
import Testing
@testable import SciaCore

/// ステータスバーに流す通知の、出す1件を替える間合い。決まりはdocs/status-bar-ticker.mdの「流し方」にある。
/// 1件を出しておくのは3秒。待っている通知1件ごとに半分にし、1秒より短くしない。
@MainActor
struct StatusBarTickerModelTests {
    /// 流せるか、読んでいる途中かを決め、出した1件を順に残す画面。
    @MainActor
    private final class Screen {
        var canShow = true
        var isHeld = false
        /// 渡された1件を出せず、その場で消す。
        var cannotDraw = false
        private(set) var shown: [String?] = []
        let clock = TestClock()
        let tuning = TuningStore(defaults: nil)
        private(set) lazy var model: StatusBarTickerModel = {
            tuning.setValue(3, for: TuningCatalog.statusBarTickerDuration)
            tuning.setValue(1, for: TuningCatalog.statusBarTickerMinimumDuration)
            tuning.setValue(0.5, for: TuningCatalog.statusBarTickerShrink)
            tuning.setValue(3, for: TuningCatalog.statusBarTickerCapacity)
            let model = StatusBarTickerModel(tuning: tuning, clock: clock) { [weak self] in self?.canShow ?? false }
            model.isHeld = { [weak self] in self?.isHeld ?? false }
            model.onChange = { [weak self] item in
                guard let self else { return }
                shown.append(item?.id)
                if cannotDraw, item != nil { self.model.clear() }
            }
            return model
        }()

        func receive(_ ids: String...) {
            let account = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil)
            for id in ids {
                model.receive(StatusBarTickerItem(id: id, kind: .favourite, account: account, subject: .none))
            }
        }

        /// 時計を0.2秒ずつ、決まった回数だけ進める。出している間は0.2秒ごとに見るので、その待ちが始まってから進め、終わったら次の待ちまで待つ。
        func pass(checks: Int) async throws {
            for _ in 0..<checks {
                try await clock.advance(afterSleeping: .milliseconds(200))
            }
        }

        /// 出したものが`count`個になるまで、時計を進めずに待つ。
        func waitForChange(_ count: Int) async throws {
            try await waitUntil { self.shown.count >= count }
        }

        /// 出している1件が、次に見るのを待っている。
        func waitForCheck() async throws {
            try await waitUntil { self.clock.sleeperCount(remaining: .milliseconds(200)) >= 1 }
        }
    }

    /// 出しておく時間が過ぎたら消す。
    @Test func itemIsShownForDuration() async throws {
        let screen = Screen()
        screen.receive("a")
        try await screen.pass(checks: 14)
        try await screen.waitForCheck()
        #expect(screen.shown == ["a"])
        #expect(screen.model.item?.id == "a")

        try await screen.pass(checks: 1)
        try await screen.waitForChange(2)
        #expect(screen.shown == ["a", nil])
        #expect(screen.model.item == nil)
    }

    /// 出している間に届いたら、待っている数だけ出しておく時間を短くし、消さずに次へ入れ替える。
    @Test func waitingItemsShortenDuration() async throws {
        let screen = Screen()
        screen.receive("a")
        try await screen.pass(checks: 3)
        screen.receive("b", "c")
        try await screen.pass(checks: 1)
        try await screen.waitForCheck()
        #expect(screen.shown == ["a"])

        try await screen.pass(checks: 1)
        try await screen.waitForChange(2)
        #expect(screen.shown == ["a", "b"])

        // 残りの1件が待っているので、3秒の半分。
        try await screen.pass(checks: 7)
        try await screen.clock.advance(afterSleeping: .milliseconds(100))
        try await screen.waitForChange(3)
        #expect(screen.shown == ["a", "b", "c"])

        try await screen.pass(checks: 15)
        try await screen.waitForChange(4)
        #expect(screen.shown == ["a", "b", "c", nil])
    }

    /// 出している間に流せなくなったら、待っている分ごと捨てて消す。流せない間に届いたものも捨てる。
    @Test func nothingIsShownWhileUnavailable() async throws {
        let screen = Screen()
        screen.receive("a", "b")
        screen.canShow = false
        try await screen.pass(checks: 1)
        try await screen.waitForChange(2)
        #expect(screen.shown == ["a", nil])

        screen.receive("c")
        #expect(screen.shown == ["a", nil])

        screen.canShow = true
        screen.receive("d")
        try await screen.pass(checks: 15)
        try await screen.waitForChange(4)
        #expect(screen.shown == ["a", nil, "d", nil])
    }

    /// 流せるかが変わったと伝えられたら、次に見るのを待たずに消す。流せるままなら、そのまま出しておく。
    /// そのあとに届いた1件は、消した分の残り時間によらず、決まった時間だけ出す。
    @Test func reevaluatingClearsAtOnce() async throws {
        let screen = Screen()
        screen.receive("a", "b")
        screen.model.reevaluate()
        #expect(screen.shown == ["a"])
        try await screen.pass(checks: 5)
        try await screen.waitForCheck()

        screen.canShow = false
        screen.model.reevaluate()
        #expect(screen.shown == ["a", nil])
        screen.model.reevaluate()
        #expect(screen.shown == ["a", nil])
        // 消したあとは、消した分の残り時間を待たない。
        try await waitUntil { screen.clock.sleeperCount == 0 }

        screen.canShow = true
        screen.receive("c")
        try await screen.pass(checks: 14)
        try await screen.waitForCheck()
        #expect(screen.shown == ["a", nil, "c"])
    }

    /// 渡された1件を画面が出せず、その場で消しても、次に届いた1件は出す。
    @Test func screenMayClearInsteadOfShowing() {
        let screen = Screen()
        screen.cannotDraw = true
        screen.receive("a")
        #expect(screen.shown == ["a", nil])
        #expect(screen.model.item == nil)

        screen.cannotDraw = false
        screen.receive("b")
        #expect(screen.shown == ["a", nil, "b"])
    }

    /// 出しておく時間は、通知が届くたびにチューニングの値から決める。
    @Test func durationFollowsTuning() async throws {
        let screen = Screen()
        _ = screen.model
        screen.tuning.setValue(1, for: TuningCatalog.statusBarTickerDuration)
        screen.receive("a")
        try await screen.pass(checks: 5)
        try await screen.waitForChange(2)
        #expect(screen.shown == ["a", nil])
    }

    /// 拡大表示で読んでいる間は、時間が過ぎても消さない。読み終えたら消す。
    @Test func itemStaysWhileHeld() async throws {
        let screen = Screen()
        screen.receive("a")
        screen.isHeld = true
        try await screen.pass(checks: 20)
        try await screen.waitForCheck()
        #expect(screen.shown == ["a"])

        screen.isHeld = false
        try await screen.pass(checks: 1)
        try await screen.waitForChange(2)
        #expect(screen.shown == ["a", nil])
    }

    /// ステータスバーが戻る途中に届いたら、戻り終えてから出す。それまでに流せなくなったら捨てる。流せない間に届いたものは、戻り終えたときに流せても出さない。
    @Test func arrivalWaitsForStatusBar() async throws {
        let screen = Screen()
        screen.model.isStatusBarReturning = true
        screen.receive("a", "b")
        #expect(screen.shown.isEmpty)
        screen.model.isStatusBarReturning = false
        #expect(screen.shown == ["a"])
        screen.model.isStatusBarReturning = false
        #expect(screen.shown == ["a"])
        screen.model.clear()

        screen.model.isStatusBarReturning = true
        screen.receive("c")
        screen.canShow = false
        screen.model.isStatusBarReturning = false
        screen.canShow = true
        screen.receive("d")
        #expect(screen.shown == ["a", nil, "d"])
        screen.model.clear()

        screen.model.isStatusBarReturning = true
        screen.canShow = false
        screen.receive("e")
        screen.canShow = true
        screen.model.isStatusBarReturning = false
        #expect(screen.shown == ["a", nil, "d", nil])
    }
}
