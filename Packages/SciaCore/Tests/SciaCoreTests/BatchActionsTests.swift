import Foundation
@testable import SciaCore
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

    /// 1回分を送る処理。間隔を渡さなければ、あけずに送る。
    private func makeRun(
        _ statuses: [Status],
        interval: Duration = .zero,
        clock: TestClock = TestClock(),
        isReblogged: @escaping @MainActor (Status) -> Bool = { $0.displayed.reblogged },
        unreblog: @escaping @MainActor (Status) async throws -> Void,
        reblog: @escaping @MainActor (Status) async throws -> Void
    ) -> BatchReblogRun {
        BatchReblogRun(plan: BatchReblogPlan(statuses: statuses, myAccountID: me), visibility: .accountDefault, interval: { interval }, clock: clock, isReblogged: isReblogged, unreblog: unreblog) { status, _ in
            try await reblog(status)
        }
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
        let run = makeRun([status("1"), status("2", reblogged: true), status("3")], interval: .seconds(1), clock: clock) { status in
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
        let run = makeRun([status("1"), status("2", reblogged: true), status("3")]) { status in
            log.sent.append("unreblog \(status.id)")
        } reblog: { status in
            if status.id == "2", log.failsReblog { throw Failure() }
            log.sent.append("reblog \(status.id)")
        }

        guard case .failed(let index, _, _) = await run.run() else {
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
        let run = makeRun([status("1", reblogged: true)], clock: clock) { status in
            log.sent.append("unreblog \(status.id)")
        } reblog: { status in
            log.sent.append("reblog \(status.id) reblogged=\(status.reblogged)")
            if rejections > 0 {
                rejections -= 1
                throw MastodonAPIError(statusCode: 422, message: "既にブーストされています")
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
        let run = makeRun([status("1"), status("2")], isReblogged: { boostedElsewhere.contains($0.id) || $0.reblogged }) { status in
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

    /// セッションを閉じて呼び出したタスクがキャンセルされたら、間隔の待機も中止して停止する。
    @Test func cancellingRunStopsWaitingForInterval() async throws {
        let clock = TestClock()
        let run = makeRun([status("1"), status("2")], interval: .seconds(5), clock: clock) { _ in } reblog: { _ in }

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
        let run = makeRun([status("1"), status("2")], interval: .seconds(1), clock: clock) { _ in } reblog: { status in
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

    /// 先に始めた分が同じ投稿を送っている間は、送り終えるのを待ってから送る。取り消した直後のブーストを再送するまでの間も待つ。
    /// ブースト済みかは、待ったあとの状態で確かめる。
    @Test func runWaitsWhileEarlierRunSendsSamePost() async throws {
        let clock = TestClock()
        let log = Log()
        var isReblogged = true
        let earlier = makeRun([status("1")], clock: clock, isReblogged: { _ in isReblogged }) { _ in
            log.sent.append("earlier unreblog")
            isReblogged = false
        } reblog: { _ in
            log.sent.append("earlier reblog")
            guard !log.failsReblog else { throw MastodonAPIError(statusCode: 422, message: "既にブーストされています") }
            isReblogged = true
        }
        let next = makeRun([status("1")], isReblogged: { _ in isReblogged }) { _ in
            log.sent.append("next unreblog")
        } reblog: { _ in
            log.sent.append("next reblog")
        }

        let earlierOutcome = Task { await earlier.run() }
        try await waitUntil { clock.sleeperCount(remaining: .seconds(1)) >= 1 }
        let nextOutcome = Task { await next.run(after: [earlier]) }
        try await waitUntil { next.waiting != nil }
        #expect(log.sent == ["earlier unreblog", "earlier reblog"])

        log.failsReblog = false
        clock.advance(by: .seconds(1))
        guard case .finished = await earlierOutcome.value, case .finished = await nextOutcome.value else {
            Issue.record("送り終えていない")
            return
        }
        #expect(log.sent == ["earlier unreblog", "earlier reblog", "earlier reblog", "next unreblog", "next reblog"])
    }

    /// 先に始めた分が同じ投稿を送り終えるのを待っている間に、停止するか、セッションを閉じて呼び出したタスクがキャンセルされたら、待たずに終了する。
    @Test(arguments: [true, false])
    func stoppingEndsWaitForEarlierRun(cancelsTask: Bool) async throws {
        let gate = Gate()
        var sent: [String] = []
        let earlier = makeRun([status("1")]) { _ in } reblog: { _ in try await gate.wait() }
        let next = makeRun([status("1")]) { _ in } reblog: { sent.append($0.id) }
        let earlierOutcome = Task { await earlier.run() }
        try await waitUntil { gate.waiterCount >= 1 }
        let nextOutcome = Task { await next.run(after: [earlier]) }
        try await waitUntil { next.waiting != nil }

        if cancelsTask {
            nextOutcome.cancel()
        } else {
            next.stop()
        }

        guard case .stopped = await nextOutcome.value else {
            Issue.record("止まっていない")
            return
        }
        #expect(sent.isEmpty)
        #expect(gate.waiterCount == 1)
        gate.open()
        _ = await earlierOutcome.value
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
