import SciaTesting
import Testing
@testable import SciaCore

@MainActor
struct TaskScopeTests {
    /// 正常に終わった処理は、閉じるまで溜まらずに外れる。
    @Test func finishedTaskLeaves() async throws {
        let scope = TaskScope()
        let gate = Gate()
        scope.run(.action) { try? await gate.wait() }
        #expect(scope.runningCount == 1)
        gate.open()
        try await waitUntil { scope.runningCount == 0 }
    }

    /// 閉じると走っている処理を取り消し、以後は何も始めない。
    @Test func closeCancelsAndRefusesNewWork() async throws {
        let scope = TaskScope()
        let gate = Gate()
        var cancelled = false
        scope.run(.action) {
            do { try await gate.wait() } catch { cancelled = true }
        }
        try await waitUntil { gate.waiterCount == 1 }
        scope.close()
        try await waitUntil { scope.runningCount == 0 }
        #expect(cancelled)

        var ran = false
        #expect(scope.run(.action) { ran = true } == nil)
        #expect(scope.runningCount == 0)
        #expect(!ran)
    }

    /// すぐ始める処理は、最初に待つところまで、呼んだところで走る。走り終えたら外れ、閉じると取り消す。
    @Test func immediateTaskRunsBeforeReturning() async throws {
        let scope = TaskScope()
        let gate = Gate()
        var started = false
        var cancelled = false
        scope.runImmediately(.action) {
            started = true
            do { try await gate.wait() } catch { cancelled = true }
        }
        #expect(started)
        #expect(scope.runningCount == 1)
        try await waitUntil { gate.waiterCount == 1 }
        scope.close()
        try await waitUntil { scope.runningCount == 0 }
        #expect(cancelled)
    }

    /// すぐ始める処理が、最初に待つ前に所有者を閉じても、その処理を取り消す。
    @Test func immediateTaskClosingItsScopeIsCancelled() async throws {
        let scope = TaskScope()
        let gate = Gate()
        var cancelled = false
        scope.runImmediately(.action) {
            scope.close()
            do { try await gate.wait() } catch { cancelled = true }
        }
        try await waitUntil { scope.runningCount == 0 }
        #expect(cancelled)
    }

    /// 待たずに走り終えたすぐ始める処理も、走っている処理として残らない。
    @Test func immediateTaskFinishingSynchronouslyLeaves() async throws {
        let scope = TaskScope()
        var ran = false
        scope.runImmediately(.action) { ran = true }
        #expect(ran)
        #expect(scope.runningCount == 0)
        await scope.waitForRunning()
    }

    /// 親を閉じると、子の処理も止まる。
    @Test func closingParentClosesChildren() async throws {
        let parent = TaskScope()
        let child = parent.child()
        let grandchild = child.child()
        let gate = Gate()
        child.run(.action) { try? await gate.wait() }
        grandchild.run(.action) { try? await gate.wait() }
        try await waitUntil { gate.waiterCount == 2 }
        #expect(parent.runningCount == 2)

        parent.close()
        #expect(child.isClosed)
        #expect(grandchild.isClosed)
        try await waitUntil { parent.runningCount == 0 && gate.waiterCount == 0 }
        #expect(grandchild.run(.action) {} == nil)
    }

    /// 閉じたあとも、子の取り消した処理が走り終えるまでは数える。止めたあとに何も起きないことを、走り終えたかで確かめるため。
    @Test func closedParentCountsChildWorkUntilItEnds() async throws {
        let parent = TaskScope()
        let child = parent.child()
        let gate = Gate()
        child.run(.action) { try? await gate.wait() }
        parent.close()
        // 取り消した処理は、まだ戻り切っていない。
        #expect(parent.runningCount == 1)
        try await waitUntil { parent.runningCount == 0 }
        _ = child
    }

    /// 始めた直後、走り出す前に閉じたら、中身を動かさない。取り消しだけでは、まだ始まっていない処理の中身は止まらないため。
    @Test func closingBeforeStartSkipsOperation() async throws {
        let scope = TaskScope()
        var ran = false
        let task = scope.run(.action) { ran = true }
        scope.close()
        await task?.value
        #expect(!ran)
        #expect(scope.runningCount == 0)
    }

    /// 前のものを取り消して始め直したら、走り出す前に取り消された前のものは動かさない。
    @Test func replacedBeforeStartSkipsOperation() async throws {
        let scope = TaskScope()
        var ran: [String] = []
        let first = scope.run(key: "mute:1", .replacing, .action) { ran.append("first") }
        let second = scope.run(key: "mute:1", .replacing, .action) { ran.append("second") }
        await first?.value
        await second?.value
        #expect(ran == ["second"])
    }

    /// 子を持つものが捨てられても、子の取り消した処理が走り終えるまでは、親が数える。
    @Test func releasedChildWorkIsCountedUntilItEnds() async throws {
        let parent = TaskScope()
        let gate = Gate()
        let started = Gate()
        var child: TaskScope? = parent.child()
        child?.run(.action) {
            started.open()
            // 取り消しを受けても、Gateが開くまで戻らない後始末。
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    Task { try? await gate.wait(); continuation.resume() }
                }
            } onCancel: {}
        }
        try await started.wait()
        child = nil
        #expect(parent.runningCount == 1)
        gate.open()
        try await waitUntil { parent.runningCount == 0 }
    }

    /// 新しい処理を始めないと決めたら、走っている処理は子のものも最後まで走らせ、まだ走り出していない処理と、あとから頼まれた処理は始めない。あとから作った子も同じ。
    @Test func stoppingAcceptanceFinishesRunningWork() async throws {
        let parent = TaskScope()
        let child = parent.child()
        let gate = Gate()
        var log: [String] = []
        child.run(.action) {
            try? await gate.wait()
            log.append(Task.isCancelled ? "取り消し" : "完了")
        }
        try await waitUntil { gate.waiterCount == 1 }
        let waiting = child.run(.action) { log.append("走り出す前") }

        parent.stopAccepting()
        for scope in [parent, child, parent.child()] {
            #expect(!scope.isClosed)
            #expect(scope.run(.action) { log.append("あとから") } == nil)
            #expect(scope.run(key: "key", .replacing, .action) { log.append("あとから") } == nil)
        }
        await waiting?.value
        gate.open()
        try await waitUntil { parent.runningCount == 0 }
        #expect(log == ["完了"])

        parent.close()
        #expect(child.isClosed)
    }

    /// 閉じた親から作った子は、閉じたまま作る。
    @Test func childOfClosedScopeIsClosed() {
        let parent = TaskScope()
        parent.close()
        #expect(parent.child().isClosed)
    }

    /// 子を持つもの（閉じたプロフィールなど）が捨てられたら、子の処理を止める。
    @Test func releasingChildCancelsItsWork() async throws {
        let parent = TaskScope()
        let gate = Gate()
        var child: TaskScope? = parent.child()
        child?.run(.action) { try? await gate.wait() }
        try await waitUntil { gate.waiterCount == 1 }
        child = nil
        try await waitUntil { gate.waiterCount == 0 && parent.runningCount == 0 }
    }

    /// 走っている間は、同じ名前の処理を重ねて始めない。走り終えたら、また始められる。
    @Test func skipsWhileRunning() async throws {
        let scope = TaskScope()
        let gate = Gate()
        var count = 0
        let first = scope.run(key: "delete:1", .skippingWhileRunning, .action) {
            count += 1
            try? await gate.wait()
        }
        #expect(first != nil)
        #expect(scope.run(key: "delete:1", .skippingWhileRunning, .action) { count += 1 } == nil)
        #expect(scope.isRunning(key: "delete:1"))
        gate.open()
        await first?.value
        #expect(!scope.isRunning(key: "delete:1"))
        await scope.run(key: "delete:1", .skippingWhileRunning, .action) { count += 1 }?.value
        #expect(count == 2)
    }

    /// 前のものを取り消して始め直す。取り消した処理が後から終わっても、新しいものの名前は残る。
    @Test func replacingCancelsPrevious() async throws {
        let scope = TaskScope()
        let firstGate = Gate()
        let secondGate = Gate()
        var cancelled = false
        let first = scope.run(key: "mute:1", .replacing, .action) {
            do { try await firstGate.wait() } catch { cancelled = true }
        }
        try await waitUntil { firstGate.waiterCount == 1 }
        scope.run(key: "mute:1", .replacing, .action) { try? await secondGate.wait() }
        await first?.value
        #expect(cancelled)
        #expect(scope.isRunning(key: "mute:1"))
        #expect(scope.runningCount == 1)
        secondGate.open()
        try await waitUntil { scope.runningCount == 0 }
        #expect(!scope.isRunning(key: "mute:1"))
    }

    /// 走っている処理が終わるまで待つ。
    @Test func waitsForRunning() async throws {
        let scope = TaskScope()
        let gate = Gate()
        var finished = false
        scope.run(.action) {
            try? await gate.wait()
            finished = true
        }
        let waiting = Task { await scope.waitForRunning() }
        try await waitUntil { gate.waiterCount == 1 }
        #expect(!finished)
        gate.open()
        await waiting.value
        #expect(finished)
    }

    /// 始めるときに指定した目的を、中の処理と、中で作るTaskに引き継ぐ。名前を付けて始めたときも同じ。
    @Test func runDeclaresPurpose() async throws {
        let scope = TaskScope()
        var purposes: [RequestPurpose?] = []
        await scope.run(.display) {
            purposes.append(RequestPurpose.current)
            await Task { @MainActor in purposes.append(RequestPurpose.current) }.value
        }?.value
        await scope.run(key: "poll", .replacing, .prefetch) {
            purposes.append(RequestPurpose.current)
        }?.value
        #expect(purposes == [.display, .display, .prefetch])
    }

    /// 所有者を通らずに始める処理も、指定した目的を中へ引き継ぐ。通信しないと明示した処理は、呼び出し元の目的も引き継がない。
    @Test func taskDeclaresPurpose() async {
        var purposes: [RequestPurpose?] = []
        await Task(.prefetch) { purposes.append(RequestPurpose.current) }.value
        await RequestPurpose.$current.withValue(.action) {
            await Task(.withoutRequests) { purposes.append(RequestPurpose.current) }.value
            _ = try? await Task.immediate(.withoutRequests) { purposes.append(RequestPurpose.current) }.value
        }
        #expect(purposes == [.prefetch, nil, nil])
    }

    /// 閉じるときに、Taskでない処理も止める。閉じたあとに登録したものはすぐ呼ぶ。
    @Test func closeActionsRunOnce() {
        let scope = TaskScope()
        var calls = 0
        scope.onClose { calls += 1 }
        scope.close()
        scope.close()
        #expect(calls == 1)
        scope.onClose { calls += 1 }
        #expect(calls == 2)
    }
}
