import Foundation
import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
@testable import Scia

/// タブに置いたプロフィールの、アカウントを読むまでの画面。並びに出たときにアカウントを読み、開くまで画面を差し替えない。
/// 決まりはdocs/tabs.mdの「プロフィール」にある。
@MainActor
@Suite(.failureState)
struct ProfileTabLoadingTests {
    private static let account = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil)

    /// 読み込みの結果を、呼ばれた順に返す。読んだ回数と、通信の目的を記録する。
    private final class Fetcher: Sendable {
        private let state: Mutex<(results: [Result<Account, any Error>], purposes: [RequestPurpose?])>
        private let gate: Gate

        /// - Parameter gate: 開くまで、結果を返さない。
        init(_ results: [Result<Account, any Error>], after gate: Gate = Gate(isOpen: true)) {
            state = Mutex((results, []))
            self.gate = gate
        }

        var purposes: [RequestPurpose?] { state.withLock { $0.purposes } }

        func fetch() async throws -> Account {
            let purpose = RequestPurpose.current
            let result = state.withLock { state in
                state.purposes.append(purpose)
                return state.results.removeFirst()
            }
            try await gate.wait()
            return try result.get()
        }
    }

    @MainActor
    private final class Opened {
        let loading: ProfileTabLoadingViewController
        let tasks = TaskScope()
        var accounts: [Account] = []
        var loaded: [Account] = []
        /// 「ログインし直す」を選択したアカウント。
        var loginRequests: [RequestAccount] = []
        private var window: UIWindow?

        init(fetcher: Fetcher) {
            loading = ProfileTabLoadingViewController(title: "@bob", tasks: tasks) { try await fetcher.fetch() }
            loading.onAccount = { [weak self] in self?.accounts.append($0) }
            loading.onLoad = { [weak self] in self?.loaded.append($0) }
            loading.onLogIn = { [weak self] in self?.loginRequests.append($0) }
        }

        /// 頼んだ読み込みが終わるまで待つ。
        func settle() async throws {
            try await waitUntil { tasks.runningCount == 0 }
        }

        /// 読めなかったときの表示。
        var failure: UIContentUnavailableConfiguration? {
            loading.view.layoutIfNeeded()
            let configuration = loading.contentUnavailableConfiguration as? UIContentUnavailableConfiguration
            return configuration?.text == ProfileTexts.loadFailure ? configuration : nil
        }

        func show() throws {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            window.rootViewController = UINavigationController(rootViewController: loading)
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            self.window = window
        }

        func close() {
            tasks.close()
            window?.isHidden = true
            window?.rootViewController = nil
        }
    }

    /// 開く前に読んだアカウントは、アバターのためにすぐ渡し、画面の差し替えは開いたときにする。再読み込みしない。
    @Test func loadsBeforeOpeningAndReplacesWhenOpened() async throws {
        let fetcher = Fetcher([.success(Self.account)])
        let opened = Opened(fetcher: fetcher)
        defer { opened.close() }

        opened.loading.loadAccount()
        try await waitUntil { opened.accounts.map(\.id) == ["2"] }
        #expect(opened.loaded.isEmpty)

        try opened.show()

        #expect(opened.loaded.map(\.id) == ["2"])
        #expect(fetcher.purposes == [.display])
    }

    /// 並びに出たときに読めなかったら、初めて開いたときに再読み込みする。
    @Test func retriesOnFirstOpenAfterFailure() async throws {
        let fetcher = Fetcher([.failure(URLError(.notConnectedToInternet)), .success(Self.account)])
        let opened = Opened(fetcher: fetcher)
        defer { opened.close() }

        opened.loading.loadAccount()
        try await opened.settle()

        try opened.show()

        try await waitUntil { opened.loaded.map(\.id) == ["2"] }
        #expect(opened.accounts.map(\.id) == ["2"])
        #expect(fetcher.purposes == [.display, .display])
    }

    /// 読めなかったら、開く前でも、頼まれたときに再読み込みする。読めていたら再読み込みせず、アカウントをもう一度渡す。
    /// 並びが変わるたびに、アバターのないプロフィールを再読み込みするため。
    @Test func loadAccountRetriesFailureAndRepeatsLoadedAccount() async throws {
        let fetcher = Fetcher([.failure(URLError(.notConnectedToInternet)), .success(Self.account)])
        let opened = Opened(fetcher: fetcher)
        defer { opened.close() }
        opened.loading.loadAccount()
        try await opened.settle()

        opened.loading.loadAccount()
        try await waitUntil { opened.accounts.map(\.id) == ["2"] }
        opened.loading.loadAccount()

        #expect(opened.accounts.map(\.id) == ["2", "2"])
        #expect(fetcher.purposes.count == 2)
        #expect(opened.loaded.isEmpty)
    }

    /// 電波が戻ったときなどに、読めなかったものだけを読む。まだ読んでいないものと、読めたものは読まない。開いていれば、読めたら画面を差し替えさせる。
    @Test func recoveryReadsOnlyFailedAccount() async throws {
        let fetcher = Fetcher([.failure(URLError(.notConnectedToInternet)), .failure(URLError(.notConnectedToInternet)), .success(Self.account)])
        let opened = Opened(fetcher: fetcher)
        defer { opened.close() }
        opened.loading.recover()
        #expect(opened.tasks.runningCount == 0)

        opened.loading.loadAccount()
        try await opened.settle()
        try opened.show()
        try await waitUntil { opened.failure != nil }

        opened.loading.recover()
        try await waitUntil { opened.loaded.map(\.id) == ["2"] }
        #expect(fetcher.purposes == [.display, .display, .display])

        opened.loading.recover()
        #expect(opened.tasks.runningCount == 0)
    }

    /// 存在しない人のように、待っても直らない失敗なら、電波が戻っても読まない。読むたびに、失敗の表示が読み込み中と入れ替わる。
    @Test func permanentFailureIsNotReadOnRecovery() async throws {
        let opened = Opened(fetcher: Fetcher([.failure(HTTPStatusError(statusCode: 404)), .failure(HTTPStatusError(statusCode: 404))]))
        defer { opened.close() }
        opened.loading.loadAccount()
        try opened.show()
        try await opened.settle()
        #expect(opened.failure != nil)

        opened.loading.recover()
        #expect(opened.tasks.runningCount == 0)
        #expect(opened.failure != nil)
    }

    /// 読んでいる途中に、ほかの応答でログアウトが分かっても、届いたアカウントは渡し、開いていれば画面を差し替えさせる。
    @Test func givesAccountArrivingAfterLogout() async throws {
        let gate = Gate()
        let opened = Opened(fetcher: Fetcher([.success(Self.account)], after: gate))
        defer { opened.close() }
        opened.loading.loadAccount()
        try opened.show()
        try await waitUntil { gate.waiterCount == 1 }

        opened.loading.stopUntilLogin(as: RequestAccount(try SessionHarness.credential(), isOtherAccount: false))
        #expect(opened.failure != nil)
        gate.open()
        try await opened.settle()
        #expect(opened.loaded.map(\.id) == ["2"])
        #expect(opened.accounts.map(\.id) == ["2"])
    }

    /// ログアウトされたら、読んでいる途中でも、理由と「ログインし直す」を出す。そのあとは読まない。
    @Test func asksToLogInAfterLogout() async throws {
        let account = RequestAccount(try SessionHarness.credential(), isOtherAccount: false)
        let fetcher = Fetcher([.success(Self.account)])
        let opened = Opened(fetcher: fetcher)
        defer { opened.close() }
        opened.loading.loadAccount()

        opened.loading.stopUntilLogin(as: account)
        try await opened.settle()
        try opened.show()
        let failure = try #require(opened.failure)
        #expect(failure.button.title == TimelineScreenTexts.recovery(from: .loginRequired(account)))
        try #require(failure.buttonProperties.primaryAction).performWithSender(nil, target: nil)
        #expect(opened.loginRequests == [account])

        opened.loading.loadAccount()
        #expect(opened.tasks.runningCount == 0)
        #expect(opened.loaded.isEmpty)
    }

    /// ログアウトされる前に読めていたアカウントは、開いたときに渡す。理由は、差し替えたプロフィール画面が出す。
    @Test func givesLoadedAccountAfterLogout() async throws {
        let opened = Opened(fetcher: Fetcher([.success(Self.account)]))
        defer { opened.close() }
        opened.loading.loadAccount()
        try await opened.settle()

        opened.loading.stopUntilLogin(as: RequestAccount(try SessionHarness.credential(), isOtherAccount: false))
        try opened.show()
        #expect(opened.loaded.map(\.id) == ["2"])
    }

    /// 設定する前に読めていたアカウントは、設定したときに渡す。
    @Test func givesAccountLoadedBeforeObserving() async throws {
        let fetcher = Fetcher([.success(Self.account)])
        let opened = Opened(fetcher: fetcher)
        defer { opened.close() }
        opened.loading.loadAccount()
        try await waitUntil { opened.accounts.count >= 1 }
        #expect(opened.accounts.count == 1)

        var given: [Account] = []
        opened.loading.onAccount = { given.append($0) }

        #expect(given.map(\.id) == ["2"])
    }
}
