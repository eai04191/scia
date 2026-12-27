import SciaTesting
import Testing
@testable import SciaCore

@MainActor
struct LoadQueueTests {
    /// 前の読み込みが終わるまで次を始めず、頼まれた順に走らせる。
    @Test func loadsRunOneByOneInOrder() async throws {
        let queue = LoadQueue(tasks: TaskScope())
        let first = Gate()
        var log: [String] = []
        queue.add(.display) {
            log.append("1を開始")
            try? await first.wait()
            log.append("1を終了")
        }
        queue.add(.display) { log.append("2") }
        let last = queue.add(.display) { log.append("3") }
        try await waitUntil { first.waiterCount == 1 }
        #expect(log == ["1を開始"])

        first.open()
        await last?.value
        #expect(log == ["1を開始", "1を終了", "2", "3"])
    }

    /// 同じキーの読み込みは、終わるまで重ねて頼まない。頼まなかったあとも、順番は変わらない。
    @Test func sameKeyIsSkippedUntilItEnds() async throws {
        let queue = LoadQueue(tasks: TaskScope())
        let first = Gate()
        var log: [String] = []
        let keyed = queue.add(key: "最新", .display) {
            try? await first.wait()
            log.append("1")
        }
        #expect(queue.add(key: "最新", .display) { log.append("重ねた分") } == nil)
        let next = queue.add(.display) { log.append("2") }
        first.open()
        await next?.value
        #expect(log == ["1", "2"])

        await keyed?.value
        await queue.add(key: "最新", .display) { log.append("3") }?.value
        #expect(log == ["1", "2", "3"])
    }

    /// `run`は、読み終えて`beforeNext`を呼んだら、そのまま戻る。次の読み込みは、そのあとに始まる。
    @Test func nextLoadStartsAfterRunReturns() async {
        let queue = LoadQueue(tasks: TaskScope())
        var log: [String] = []
        let run = Task.immediate {
            await queue.run(.action) { log.append("読む") } beforeNext: { log.append("並べる") }
            log.append("戻る")
        }
        let next = queue.add(.display) { log.append("次") }
        await run.value
        await next?.value
        #expect(log == ["読む", "並べる", "戻る", "次"])
    }

    /// スコープが閉じるか、新しい処理を始めなくなったら、順番を待っていた読み込みを始めない。
    @Test(arguments: [true, false])
    func waitingLoadDoesNotStartAfterStopping(closes: Bool) async throws {
        let tasks = TaskScope()
        let queue = LoadQueue(tasks: tasks)
        let first = Gate()
        var hasStarted = false
        queue.add(.display) { try? await first.wait() }
        let waiting = queue.add(.display) { hasStarted = true }
        try await waitUntil { first.waiterCount == 1 }

        if closes { tasks.close() } else { tasks.stopAccepting() }
        first.open()
        await waiting?.value
        #expect(!hasStarted)
        #expect(queue.add(.display) { hasStarted = true } == nil)
    }
}
