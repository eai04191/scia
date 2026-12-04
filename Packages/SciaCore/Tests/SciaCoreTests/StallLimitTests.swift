import SciaTesting
import Testing

struct StallLimitTests {
    private static let limit: Duration = .seconds(60)

    private func run(clock: TestClock, _ body: @Sendable () async throws -> Void) async throws {
        let test = try #require(Test.current)
        try await StallLimitTrait(limit: Self.limit, clock: clock).provideScope(for: test, testCase: nil, performing: body)
    }

    /// 全体の所要時間が上限を超えても、上限時間ごとに進捗が報告されていればテストを通す。
    @Test func passesWhileProgressIsNoted() async throws {
        let clock = TestClock()
        try await run(clock: clock) {
            let progress = StallProgress.current
            for step in 0..<3 {
                progress.note("段階\(step)")
                try await clock.advance(afterSleeping: Self.limit)
                // 監視側が進捗をカウントしてから次の待機に入るのを待つ。待たずに報告すると、次のステップが前の計測区間に数えられてしまう。
                try await waitUntil { clock.sleeperCount(remaining: Self.limit) >= 1 }
            }
        }
    }

    /// 上限時間のあいだ進捗が報告されなければ、ステップの履歴をエラーメッセージに残してテストをキャンセルする。
    @Test func failsAndCancelsWhenNothingIsNoted() async throws {
        let clock = TestClock()
        let cancelled = Gate()
        await withKnownIssue {
            await #expect(throws: WaitHang.self) {
                try await run(clock: clock) {
                    StallProgress.current.note("最後に進んだ段階")
                    try await clock.advance(afterSleeping: Self.limit)
                    // 進捗のなかった計測区間のあとでハングとみなす。
                    try await clock.advance(afterSleeping: Self.limit)
                    do {
                        try await Gate().wait()
                    } catch {
                        cancelled.open()
                        throw error
                    }
                }
            }
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("0.0秒 最後に進んだ段階") }
        }
        #expect(cancelled.isOpen)
    }
}
