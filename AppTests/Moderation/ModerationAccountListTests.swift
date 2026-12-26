import Foundation
import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
@testable import Scia

/// ミュートしたユーザーとブロックしたユーザーの画面で、解除した人の行を、使う人の操作として閉じる動きで消す。
@Suite(.scratch, .failureState)
@MainActor
struct ModerationAccountListTests {
    /// ミュートとブロックのリストに11、12、13の3人を返し、関係の変更はそのとおりに変わったものとして返す応答。
    private nonisolated static func respond(to request: URLRequest) -> (Int, Data) {
        let path = request.url?.path() ?? ""
        if ["/api/v1/mutes", "/api/v1/blocks"].contains(path) {
            return (200, Data("[\(["11", "12", "13"].map(account).joined(separator: ","))]".utf8))
        }
        if request.httpMethod == "POST", let url = request.url {
            let action = url.lastPathComponent
            return (200, Data(relationship(url.deletingLastPathComponent().lastPathComponent, muting: action == "mute", blocking: action == "block").utf8))
        }
        return (200, Data("[]".utf8))
    }

    private nonisolated static func account(_ id: String) -> String {
        #"{"id":"\#(id)","username":"u\#(id)","acct":"u\#(id)@remote.example","display_name":"U\#(id)","avatar":"https://remote.example/a.png","avatar_static":"https://remote.example/a.png","header":"https://remote.example/h.png","header_static":"https://remote.example/h.png","note":"","url":"https://remote.example/@u\#(id)","fields":[],"locked":false,"bot":false,"followers_count":0,"following_count":0,"statuses_count":0,"emojis":[]}"#
    }

    private nonisolated static func relationship(_ id: String, muting: Bool, blocking: Bool) -> String {
        #"{"id":"\#(id)","following":false,"showing_reblogs":false,"notifying":false,"languages":null,"followed_by":false,"blocking":\#(blocking),"blocked_by":false,"muting":\#(muting),"muting_notifications":false,"requested":false,"requested_by":false,"domain_blocking":false,"endorsed":false,"note":""}"#
    }

    /// 解除した関係が届いたら、その人の行を消し、下の行が詰める動きで上がる。まだミュートしている関係では消さない。
    @Test func unmutedRowClosesWithMotion() async throws {
        let sessions = TestAccountSessions()
        let session = try sessions.make(transport: ScriptedTransport { Self.respond(to: $0) })
        defer { session.close() }
        let model = AccountListModel(kind: .mutes, session: session)
        let viewController = TimelineViewController.accountList(model, settings: session.settings)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UINavigationController(rootViewController: viewController)
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func cell(of accountID: String) -> UICollectionViewCell? {
            let collectionView = viewController.collectionView
            collectionView.layoutIfNeeded()
            return collectionView.visibleCells.first { cell in
                collectionView.indexPath(for: cell).flatMap(viewController.itemIdentifier) == .account(accountID)
            }
        }
        func send(_ change: UserRelationChange) async throws {
            _ = try await RequestPurpose.$current.withValue(.action) { try await session.relationships.send(change, to: "12") }
        }
        model.startIfNeeded()
        try await waitUntil { cell(of: "12") != nil }

        try await send(.mute(nil))
        #expect(cell(of: "12") != nil, "まだミュートしている人の行を消しました")

        try await send(.unmute)

        #expect(cell(of: "12") == nil, "解除した人の行が残っています")
        let below = try #require(cell(of: "13"))
        // 出てくるときのフェード（`opacity`）は読み込んだときから付いているので、詰める動きの`position`を見る。
        #expect(below.layer.animationKeys()?.contains("position") == true, "消した行の下の行が動いていません")
    }

    /// 行のスワイプは「ブロックを解除」で、選択すると解除を送り、サーバーが受け付けたら行を消す。
    @Test func swipeSendsUnblock() async throws {
        let sent = Mutex<[String]>([])
        let gate = Gate()
        let harness = try SessionHarness(transport: ScriptedTransport { request in
            if request.httpMethod == "POST" {
                sent.withLock { $0.append(request.url?.path() ?? "") }
                try await gate.wait()
            }
            return Self.respond(to: request)
        })
        let session = harness.makeSession(for: harness.credential)
        defer { session.stop() }
        let window = try SessionHarness.show(session)
        defer { window.isHidden = true }
        session.open(try #require(URL(string: "\(AppURL.scheme)://accounts/blocked").flatMap(AppURL.init)))
        let list = try #require((session.rootViewController.presentedViewController as? UINavigationController)?.viewControllers.first as? TimelineViewController)
        try await waitUntil { list.displayedItemIDs.contains(.account("11")) }

        #expect(list.accountRemoval.title == "ブロックを解除")
        let remove = try #require(list.onRemoveAccount)
        remove(Account(id: "11", username: "u11", acct: "u11@remote.example", displayName: "", avatar: nil))
        try await waitUntil { gate.waiterCount == 1 }
        #expect(sent.withLock { $0 } == ["/api/v1/accounts/11/unblock"])
        #expect(list.displayedItemIDs.contains(.account("11")))

        gate.open()
        try await waitUntil { !list.displayedItemIDs.contains(.account("11")) }
        #expect(list.displayedItemIDs == [.account("12"), .account("13")])
    }

    /// URLで開いたシートでpull to refreshして読めなかったら、チップをシートの上に出す。
    @Test func refreshFailureIsShownAboveSheet() async throws {
        let refuses = Mutex(false)
        let harness = try SessionHarness(transport: ScriptedTransport { request in
            refuses.withLock({ $0 }) ? (403, Data(#"{"error":"This action is not allowed"}"#.utf8)) : Self.respond(to: request)
        })
        let session = harness.makeSession(for: harness.credential)
        defer { session.stop() }
        let window = try SessionHarness.show(session)
        defer { window.isHidden = true }
        let overlay = NoticeOverlay.install(in: window, center: session.notices)
        session.open(try #require(URL(string: "\(AppURL.scheme)://accounts/muted").flatMap(AppURL.init)))
        let sheet = try #require(session.rootViewController.presentedViewController as? UINavigationController)
        let list = try #require(sheet.viewControllers.first as? TimelineViewController)
        try await waitUntil { list.displayedItemIDs.contains(.account("11")) && !sheet.isBeingPresented }

        refuses.withLock { $0 = true }
        list.collectionView.refreshControl?.sendActions(for: .valueChanged)
        try await waitUntil { overlay.column.stack.transientNotice != nil }
        let container = try #require(sequence(first: sheet.view, next: \.superview).first { $0.superview === window })
        #expect(try #require(window.subviews.firstIndex(of: overlay)) > #require(window.subviews.firstIndex(of: container)))
        #expect(overlay.column.frame.minY >= sheet.navigationBar.convert(sheet.navigationBar.bounds, to: window).maxY)
    }
}
