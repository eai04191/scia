import Foundation
import SciaCore
import SciaTesting
import Testing

/// 一括操作の、選択順、ブーストの送信方法、共有に渡すデータを確かめる。仕様はdocs/batch-actions.mdにある。
@MainActor
struct BatchActionsTests {
    private struct Failure: Error {}

    private let me = "9"

    /// 送信したものを、送信処理の中から記録する。
    @MainActor private final class Log {
        var sent: [String] = []
        var failsReblog = true
    }

    private func status(_ id: String, content: String = "<p>本文</p>", reblogged: Bool = false, visibility: Status.Visibility = .public, authorID: String = "2", media: [MediaAttachment] = [], reblog: Status? = nil) -> Status {
        Status(
            id: id,
            createdAt: Date(timeIntervalSince1970: 0),
            account: Account(id: authorID, username: "bob", acct: "bob", displayName: "Bob", avatar: nil),
            content: content,
            spoilerText: "",
            url: nil,
            mediaAttachments: media,
            visibility: visibility,
            reblogged: reblogged,
            reblog: reblog
        )
    }

    private func attachment(_ name: String, type: MediaAttachment.Kind = .image) -> MediaAttachment {
        MediaAttachment(id: name, type: type, url: URL(string: "https://files.example/\(name)"), previewUrl: nil)
    }

    // MARK: 選択順

    /// 選択した順に番号を付け、外したら後ろの番号を詰める。
    @Test func selectionNumbersInOrderAndClosesGaps() {
        var selection = OrderedSelection<String>()
        selection.toggle("a")
        selection.toggle("b")
        selection.toggle("c")
        #expect(selection.number(of: "c") == 3)

        selection.toggle("a")

        #expect(selection.ids == ["b", "c"])
        #expect(selection.number(of: "b") == 1)
        #expect(selection.number(of: "c") == 2)
        #expect(selection.number(of: "a") == nil)
    }

    /// タイムラインから消えた行を外し、残りの番号を詰める。
    @Test func selectionDropsRemovedRows() {
        var selection = OrderedSelection(["a", "b", "c"])

        #expect(selection.keep { $0 != "b" })

        #expect(selection.ids == ["a", "c"])
        #expect(selection.number(of: "c") == 2)
        #expect(!selection.keep { _ in true })
    }

    // MARK: ブーストの送信方法

    /// ブースト済みの投稿は付け直し、ブーストできない投稿（他人のフォロワー限定、ダイレクト）はスキップする。同じ投稿は先に選んだほうの順番で1度だけ送信する。
    @Test func planReblogsAgainSkipsUnreblogableAndDeduplicates() {
        let original = status("1")
        let plan = BatchReblogPlan(statuses: [
            status("2", reblogged: true),
            original,
            status("3", visibility: .private),
            status("4", visibility: .direct),
            status("5", reblog: original),
            status("6", visibility: .private, authorID: me),
        ], myAccountID: me)

        #expect(plan.steps.map(\.status.displayed.id) == ["2", "1", "6"])
        #expect(plan.steps.map(\.reblogsAgain) == [true, false, false])
        #expect(plan.reblogAgainCount == 1)
        #expect(plan.skippedCount == 2)
    }

    /// 選んだ順に、前のレスポンスを待ってから次を送信し、ブースト済みの投稿は取り消してから付け直す。1件ごとに間隔をあけ、最初の1件は待たない。
    @Test func runSendsInOrderWaitingForEachResponseAndInterval() async throws {
        let clock = TestClock()
        var sent: [String] = []
        let gate = Gate()
        let plan = BatchReblogPlan(statuses: [status("1"), status("2", reblogged: true), status("3")], myAccountID: me)
        let run = BatchReblog(plan: plan, interval: { .seconds(1) }, clock: clock) { status in
            sent.append("unreblog \(status.id)")
        } reblog: { status in
            sent.append("reblog \(status.id)")
            if status.id == "1" { try await gate.wait() }
        }

        let outcome = Task { await run.run() }
        try await waitUntil { sent == ["reblog 1"] }
        // レスポンスを待っている間は、次を送信しない。
        #expect(clock.sleeperCount == 0)
        gate.open()
        try await waitUntil { clock.sleeperCount(remaining: .seconds(1)) >= 1 }
        #expect(sent == ["reblog 1"])
        #expect(run.completedCount == 1)

        clock.advance(by: .seconds(1))
        try await waitUntil { clock.sleeperCount(remaining: .seconds(1)) >= 1 && sent.count >= 3 }
        #expect(sent.count == 3)
        #expect(sent == ["reblog 1", "unreblog 2", "reblog 2"])

        clock.advance(by: .seconds(1))
        guard case .finished = await outcome.value else {
            Issue.record("全部送り終えていない")
            return
        }
        #expect(sent == ["reblog 1", "unreblog 2", "reblog 2", "reblog 3"])
        #expect(run.completedCount == 3)
    }

    /// 失敗したらそこで止め、もう一度実行すると失敗した投稿から再開する。取り消したあとのブーストで失敗した投稿は、再開時には付けるだけにする。
    @Test func failureStopsAndRetryResumesFromFailedStep() async throws {
        let log = Log()
        let plan = BatchReblogPlan(statuses: [status("1"), status("2", reblogged: true), status("3")], myAccountID: me)
        let run = BatchReblog(plan: plan, interval: { .zero }, clock: TestClock()) { status in
            log.sent.append("unreblog \(status.id)")
        } reblog: { status in
            if status.id == "2", log.failsReblog { throw Failure() }
            log.sent.append("reblog \(status.id)")
        }

        guard case .failed(let index, _) = await run.run() else {
            Issue.record("失敗で止まっていない")
            return
        }
        #expect(index == 1)
        #expect(log.sent == ["reblog 1", "unreblog 2"])
        #expect(run.completedCount == 1)

        log.failsReblog = false
        guard case .finished = await run.run() else {
            Issue.record("続きを送り終えていない")
            return
        }
        #expect(log.sent == ["reblog 1", "unreblog 2", "reblog 2", "reblog 3"])
    }

    /// 取り消した直後のブーストが、サーバーが前のブーストの削除を終えていないことで拒否されたら、間をおいて再送する。付けるときは取り消したあとの状態で送信する。
    /// 再送回数を使い切ったら失敗にする。
    @Test func reblogAfterUnreblogRetriesWhileRemovalIsPending() async throws {
        let clock = TestClock()
        let log = Log()
        var rejections = 2
        let plan = BatchReblogPlan(statuses: [status("1", reblogged: true)], myAccountID: me)
        let run = BatchReblog(plan: plan, interval: { .zero }, clock: clock, isRemovalPending: { $0 is Failure }, removalRetryDelays: [.seconds(1), .seconds(2)]) { status in
            log.sent.append("unreblog \(status.id)")
        } reblog: { status in
            log.sent.append("reblog \(status.id) reblogged=\(status.reblogged)")
            if rejections > 0 {
                rejections -= 1
                throw Failure()
            }
        }

        let outcome = Task { await run.run() }
        try await clock.advance(afterSleeping: .seconds(1))
        try await waitUntil { clock.sleeperCount(remaining: .seconds(2)) >= 1 && log.sent.count >= 3 }
        #expect(log.sent.count == 3)
        clock.advance(by: .seconds(2))
        guard case .finished = await outcome.value else {
            Issue.record("再送信して済んでいない")
            return
        }
        #expect(log.sent == ["unreblog 1", "reblog 1 reblogged=false", "reblog 1 reblogged=false", "reblog 1 reblogged=false"])
    }

    /// 選択してから送信するまでの間にほかのタイムラインでブーストされた投稿も、送信直前の状態で取り消してから付け直す。
    /// 選択時点の投稿のままブーストすると、Mastodonが前のブーストを返し、選んだ順に並ばないため。
    @Test func postBoostedAfterPlanningIsRebloggedAgain() async throws {
        let log = Log()
        var boostedElsewhere: Set<String> = []
        let plan = BatchReblogPlan(statuses: [status("1"), status("2")], myAccountID: me)
        let run = BatchReblog(plan: plan, interval: { .zero }, clock: TestClock(), isReblogged: { boostedElsewhere.contains($0.id) || $0.reblogged }) { status in
            log.sent.append("unreblog \(status.id)")
        } reblog: { status in
            log.sent.append("reblog \(status.id)")
            // 1件目を送信している間に、2件目をほかのタイムラインでブーストした。
            if status.id == "1" { boostedElsewhere.insert("2") }
        }

        guard case .finished = await run.run() else {
            Issue.record("送り終えていない")
            return
        }
        #expect(log.sent == ["reblog 1", "unreblog 2", "reblog 2"])
    }

    /// 成功したブーストを記録し、選択時点の投稿より新しい状態を返す。不明な場合はブースト済みとみなす。
    @Test func interactionsRememberSettledReblog() async throws {
        let original = status("1")
        let interactions = StatusInteractions(operations: StatusInteractions.Operations(
            favourite: { _ in throw Failure() },
            unfavourite: { _ in throw Failure() },
            reblog: { _, _ in original.settingReblogged(true) },
            unreblog: { _ in throw Failure() },
            bookmark: { _ in throw Failure() },
            unbookmark: { _ in throw Failure() },
            muteConversation: { _ in throw Failure() },
            unmuteConversation: { _ in throw Failure() },
            pin: { _ in throw Failure() },
            unpin: { _ in throw Failure() }
        )) { _, _ in }
        #expect(!interactions.mayBeReblogged(original))

        #expect(try await interactions.toggle(.reblog, on: original))

        #expect(interactions.mayBeReblogged(original))
        #expect(interactions.mayBeReblogged(status("2", reblogged: true)))
    }

    /// 実行中にもう一度実行しても、重複して送信しない。失敗チップを連続して選択したときに、同じ投稿へ2回送信しないため。
    @Test func runDoesNotOverlap() async throws {
        let gate = Gate()
        let log = Log()
        let plan = BatchReblogPlan(statuses: [status("1")], myAccountID: me)
        let run = BatchReblog(plan: plan, interval: { .zero }, clock: TestClock()) { _ in } reblog: { status in
            log.sent.append("reblog \(status.id)")
            try await gate.wait()
        }

        let first = Task { await run.run() }
        try await waitUntil { gate.waiterCount == 1 }
        #expect(run.isRunning)
        #expect(await run.run().isAlreadyRunning)
        gate.open()
        guard case .finished = await first.value else {
            Issue.record("送り終えていない")
            return
        }
        #expect(log.sent == ["reblog 1"])
        #expect(!run.isRunning)
    }

    /// セッションを閉じて呼び出したタスクがキャンセルされたら、間隔の待機も中止して停止する。
    @Test func cancellingRunStopsWaitingForInterval() async throws {
        let clock = TestClock()
        let plan = BatchReblogPlan(statuses: [status("1"), status("2")], myAccountID: me)
        let run = BatchReblog(plan: plan, interval: { .seconds(5) }, clock: clock) { _ in } reblog: { _ in }

        let task = Task { await run.run() }
        try await waitUntil { clock.sleeperCount == 1 }
        task.cancel()

        guard case .stopped = await task.value else {
            Issue.record("止まっていない")
            return
        }
        #expect(clock.sleeperCount == 0)
        #expect(run.completedCount == 1)
    }

    /// 停止したら、間隔を待っている途中でも次を送信せずに終了する。完了した分はそのまま残す。
    @Test func stopEndsBeforeNextStep() async throws {
        let clock = TestClock()
        var sent: [String] = []
        let plan = BatchReblogPlan(statuses: [status("1"), status("2")], myAccountID: me)
        let run = BatchReblog(plan: plan, interval: { .seconds(1) }, clock: clock) { _ in } reblog: { status in
            sent.append(status.id)
        }

        let outcome = Task { await run.run() }
        try await waitUntil { clock.sleeperCount == 1 }
        run.stop()

        guard case .stopped = await outcome.value else {
            Issue.record("止まっていない")
            return
        }
        #expect(sent == ["1"])
        #expect(run.completedCount == 1)
    }

    /// 一括ブーストで付け直すとき、ブースト／取り消しの向きを指定して送信する。失敗したら元の状態に戻す。
    @Test func interactionsSetSendsGivenDirectionAndRestoresOnFailure() async throws {
        var shown = status("1", reblogged: true)
        var calls: [String] = []
        let interactions = StatusInteractions(operations: StatusInteractions.Operations(
            favourite: { _ in throw Failure() },
            unfavourite: { _ in throw Failure() },
            reblog: { _, _ in throw Failure() },
            unreblog: { _ in throw Failure() },
            bookmark: { _ in throw Failure() },
            unbookmark: { _ in throw Failure() },
            muteConversation: { _ in throw Failure() },
            unmuteConversation: { _ in throw Failure() },
            pin: { _ in throw Failure() },
            unpin: { _ in throw Failure() }
        )) { _, transform in
            shown = transform(shown)
            calls.append(shown.reblogged ? "on" : "off")
        }

        await #expect(throws: Failure.self) { try await interactions.set(.reblog, to: true, on: shown) }

        // ブースト済みのまま付ける向きを送信し、失敗しても取り消した状態にはしない。
        #expect(calls == ["on", "on"])
        #expect(shown.reblogged)
    }

    // MARK: 共有に渡すデータ

    /// 本文は選択順に空行でつなぎ、本文のない投稿はスキップする。メディアは選択順に、投稿ごとに添付ファイルの順で並べ、URLのないものは除く。
    @Test func sharePayloadJoinsTextsAndOrdersMedia() throws {
        let processing = MediaAttachment(id: "p", type: .video, url: nil, previewUrl: nil)
        let first = status("1", content: "<p>一つ目</p><p>二段落</p>", media: [attachment("a.png"), attachment("b.mp4", type: .video)])
        let mediaOnly = status("2", content: "", media: [processing, attachment("c.png")])
        let third = status("3", content: "<p>三つ目 :blob:</p>")

        let payload = BatchSharePayload(statuses: [third, first, mediaOnly, status("4", reblog: third)])

        // 1件内の段落は「テキストをコピー」と同じ形式のまま、投稿と投稿の間を空行でつなぐ。
        let firstText = try #require(StatusMenuTree.plainText(of: first))
        #expect(payload.text == "三つ目 :blob:\n\n" + firstText)
        #expect(payload.media.map(\.url.lastPathComponent) == ["a.png", "b.mp4", "c.png"])
        #expect(payload.media.map(\.kind) == [.image, .video, .image])
    }

    /// 本文のある投稿がなければ、テキストを渡さない。
    @Test func sharePayloadHasNoTextWithoutBodies() {
        let payload = BatchSharePayload(statuses: [status("1", content: "<p> </p>", media: [attachment("a.png")])])
        #expect(payload.text == nil)
        #expect(payload.media.count == 1)
    }

    /// メディアを選択順に1つずつダウンロードし、全体の進捗を渡す。ダウンロードできなければそこでエラーを投げ、残りはダウンロードしない。
    @Test func downloadFetchesInOrderAndStopsOnFailure() async throws {
        let targets = try ["a", "b", "c"].map { MediaTransfers.Target(url: try #require(URL(string: "https://files.example/\($0)")), kind: .image, subject: nil) }
        var fetched: [String] = []
        var progress: [Double] = []

        let files = try await BatchShareDownload.fetchAll(targets, fetch: { url, onProgress in
            fetched.append(url.lastPathComponent)
            onProgress(0.5)
            return URL(fileURLWithPath: "/tmp/\(url.lastPathComponent)")
        }, onProgress: { _, fraction in progress.append(fraction) })

        #expect(files.map(\.lastPathComponent) == ["a", "b", "c"])
        #expect(progress.map { ($0 * 6).rounded() } == [1, 2, 3, 4, 5, 6])

        fetched = []
        await #expect(throws: Failure.self) {
            _ = try await BatchShareDownload.fetchAll(targets, fetch: { url, _ in
                fetched.append(url.lastPathComponent)
                if url.lastPathComponent == "b" { throw Failure() }
                return url
            }, onProgress: { _, _ in })
        }
        #expect(fetched == ["a", "b"])
    }
}
