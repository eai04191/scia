import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 入れられたジョブを、`run()`を呼ぶまで走らせない実行先。変化を待っているタスクが再開されるところを、流す処理の途中で捕まえるのに使う。
private final class ManualTaskExecutor: TaskExecutor {
    private let state = Mutex<(jobs: [UnownedJob], onNextEnqueue: (@Sendable () -> Void)?)>(([], nil))

    /// 次にジョブを入れられたときに、入れる側のスレッドで1回だけ呼ぶ。
    func onNextEnqueue(_ action: @escaping @Sendable () -> Void) {
        state.withLock { $0.onNextEnqueue = action }
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        let action = state.withLock { state in
            state.jobs.append(job)
            defer { state.onNextEnqueue = nil }
            return state.onNextEnqueue
        }
        action?()
    }

    func run() {
        while let job = state.withLock({ $0.jobs.isEmpty ? nil : $0.jobs.removeFirst() }) {
            job.runSynchronously(on: asUnownedTaskExecutor())
        }
    }
}

struct ReceivedAccountsDeliveryTests {
    /// 受け取ったアカウントを流している間も、ほかのスレッドが`changes`を読める。
    /// 受け取るタスクの取り消しも`changes`と同じロックを待つので、流す側がロックを持ったままだと、互いを待って固まる。
    @Test func changesCanBeReadWhileDelivering() async throws {
        let received = ReceivedAccounts()
        let executor = ManualTaskExecutor()
        let changes = received.changes
        let receiving = Task(executorPreference: executor) {
            for await _ in changes {}
        }
        // 変化を待つところまで進める。
        executor.run()
        executor.onNextEnqueue {
            let hasRead = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                _ = received.changes
                hasRead.signal()
            }
            hasRead.wait()
        }

        let isDelivered = Mutex(false)
        Thread.detachNewThread {
            received.remember([Account(id: "1", username: "alice", acct: "alice", displayName: "", avatar: nil)], order: received.nextOrder())
            isDelivered.withLock { $0 = true }
        }
        try await waitUntil { isDelivered.withLock { $0 } }

        receiving.cancel()
        executor.run()
        await receiving.value
    }
}
