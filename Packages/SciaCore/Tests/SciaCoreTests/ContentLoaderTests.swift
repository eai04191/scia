import Foundation
import Observation
import SciaTesting
import Testing
@testable import SciaCore

/// 1度読んで出す画面の、読み込み中、読めた、読めなかったの移り変わり。
@MainActor
struct ContentLoaderTests {
    /// 頼まれるたびに、順に決めた結果を返す。門が閉じている間は返さない。
    @MainActor
    private final class Source {
        var results: [Result<String, any Error>]
        var gate = Gate(isOpen: true)
        private(set) var loadCount = 0

        init(_ results: [Result<String, any Error>]) {
            self.results = results
        }

        func load() async throws -> String {
            loadCount += 1
            let result = results.removeFirst()
            try await gate.wait()
            return try result.get()
        }
    }

    private static let refusal = MastodonAPIError(statusCode: 403, message: "だめ", serverMessage: "だめ")

    private static func label(_ state: ContentLoader<String>.State) -> String {
        switch state {
        case .loading: "読み込み中"
        case .loaded(let value): value
        case .failed: "失敗"
        }
    }

    /// 読めなければ理由を出し、再試行したら読み込み中に戻して読む。始めるのも再試行も、重ねて頼まれたら1度だけ読む。
    @Test func failureIsReadAgain() async throws {
        let source = Source([.failure(Self.refusal), .success("中身")])
        let loader = ContentLoader { try await source.load() }
        var shown: [String] = []
        loader.onChange = { [weak loader] in
            guard let loader else { return }
            shown.append(Self.label(loader.state))
        }
        #expect(Self.label(loader.state) == "読み込み中")

        loader.startIfNeeded()
        loader.startIfNeeded()
        try await waitUntil { !shown.isEmpty }
        guard case .failed(let reason) = loader.state else {
            Issue.record("失敗を伝えていません: \(shown)")
            return
        }
        #expect(reason == ErrorPresentation(Self.refusal))

        loader.startIfNeeded()
        #expect(source.loadCount == 1)
        loader.retry()
        loader.retry()
        #expect(shown == ["失敗", "読み込み中"])
        try await waitUntil { shown.count >= 3 }
        #expect(shown == ["失敗", "読み込み中", "中身"])

        loader.retry()
        #expect(source.loadCount == 2)
        #expect(Self.label(loader.state) == "中身")
    }

    /// 通信は、使う人の操作として送る。
    @Test func loadsAsUserAction() async throws {
        let loader = ContentLoader { RequestPurpose.current }
        loader.startIfNeeded()
        try await waitUntil { if case .loaded = loader.state { true } else { false } }
        guard case .loaded(let purpose) = loader.state else { return }
        #expect(purpose == .action)
    }

    /// 画面と一緒に手放したら、読むのをやめる。
    @Test func releasingStopsLoading() async throws {
        let source = Source([.success("中身")])
        source.gate = Gate()
        var isCancelled = false
        var loader: ContentLoader<String>? = ContentLoader {
            do {
                return try await source.load()
            } catch {
                isCancelled = error is CancellationError
                throw error
            }
        }
        loader?.startIfNeeded()
        try await waitUntil { source.gate.waiterCount == 1 }

        loader = nil
        try await waitUntil { isCancelled }
    }

    /// 値を追って描く画面にも、変わったことが届く。
    @Test func stateIsObservable() async throws {
        let source = Source([.success("中身")])
        let loader = ContentLoader { try await source.load() }
        var states = Observations({ Self.label(loader.state) }).makeAsyncIterator()
        #expect(await states.next() == "読み込み中")
        loader.startIfNeeded()
        #expect(await states.next() == "中身")
    }
}
