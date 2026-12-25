import Foundation
import SciaCore
import SciaTesting
import Testing
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct OtherAccountsTests {
    /// 同じアカウントを開いている2つのウィンドウと、そのほかのアカウント。
    @MainActor
    private struct Windows {
        let registry: AccountRegistry
        let first: OtherAccounts
        let second: OtherAccounts
        /// `first`から見たほかのアカウント。
        let account: OtherAccount
        let firstReports = Recorded()
        let secondReports = Recorded()
        private let tasks = TaskScope()

        init() throws {
            let me = try OtherAccountsTests.credential("me")
            let registry = try AccountRegistry(storage: MemoryStorage([me, OtherAccountsTests.credential("other")]), defaults: TestScratch.defaults("net.mizle.scia.tests"))
            self.registry = registry
            let settings = AppSettings.isolated()
            let shared = SignedInAccounts(settings: settings, registry: { registry }, transport: TagTransport())
            first = OtherAccounts(current: me, tasks: tasks, settings: settings, shared: shared)
            second = OtherAccounts(current: me, tasks: tasks, settings: settings, shared: shared)
            account = try #require(first.list(loadsProfiles: false).first)
            for (window, reports) in [(first, firstReports), (second, secondReports)] {
                window.onHashtagDone = { _, title in reports.done.append(title) }
                window.onHashtagFailure = { _, title, _ in reports.failures.append(title) }
            }
        }
    }

    /// ハッシュタグの状態はウィンドウをまたいで共有するが、済んだことは操作したウィンドウにだけ出す。
    @Test func hashtagChangeIsReportedToTheWindowThatMadeIt() async throws {
        let windows = try Windows()

        windows.first.hashtagActions(for: windows.account).follow?.turnOn("swift")

        try await waitUntil { windows.firstReports.done.count >= 1 }
        #expect(windows.firstReports.done == [HashtagChangeTexts.followed("swift")])
        #expect(windows.secondReports.done.isEmpty)
    }

    /// 出したままのメニューから、ログアウトしたアカウントのハッシュタグの項目を選択したら、変えられなかったことを出す。
    @Test func hashtagChangeAfterLoggingOutIsReported() async throws {
        let windows = try Windows()
        let actions = windows.first.hashtagActions(for: windows.account)

        try windows.registry.remove(windows.account.credential.id)
        actions.follow?.turnOn("swift")

        try await waitUntil { windows.firstReports.failures.count >= 1 }
        #expect(windows.firstReports.failures == [HashtagChangeTexts.followFailure])
        #expect(windows.firstReports.done.isEmpty)
    }

    private static func credential(_ username: String) throws -> Credential {
        Credential(instance: try #require(URL(string: "https://\(username).example")), accessToken: "token", clientID: "client", clientSecret: "secret", accountID: username, username: username)
    }
}

/// どの要求にも、ハッシュタグ1つを返す。
private struct TagTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        return (Data(#"{"name":"swift","url":"https://other.example/tags/swift","history":[]}"#.utf8), response)
    }
}

/// 渡された見出し。
@MainActor
private final class Recorded {
    var done: [String] = []
    var failures: [String] = []
}
