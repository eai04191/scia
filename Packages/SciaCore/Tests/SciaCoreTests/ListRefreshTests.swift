import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// pull to refreshがいつ終わるか。どの一覧のモデルにも同じ決まりを当てはめる。決まりはdocs/pull-status.mdの「pull to refresh」にある。
@Suite(.serialized)
@MainActor
struct ListRefreshTests {
    /// pull to refreshしたあとに止まったら、読み込みが始まる前でも、読んでいる途中でも、そこで終わる。
    @Test(arguments: TestedList.allCases, [true, false])
    func refreshEndsWhenStopped(list: TestedList, beforeLoading: Bool) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        let gate = Gate()
        server.answer { _ in
            try await gate.wait()
            return .page
        }

        let refresh = RefreshInProgress(model)
        if !beforeLoading {
            try await waitUntil { gate.waiterCount >= 1 }
        }
        model.stop()

        try await waitUntil { refresh.hasEnded }
    }
}

/// 始めたpull to refresh。始めた側と同じ区間で待ち始めるので、読み込みのタスクが走り始める前のことも確かめられる。
@MainActor
private final class RefreshInProgress {
    private(set) var hasEnded = false

    init(_ model: ListModelDriver) {
        Task.immediate {
            await model.refresh()
            self.hasEnded = true
        }
    }
}
