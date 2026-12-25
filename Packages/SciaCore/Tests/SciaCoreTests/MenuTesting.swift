import Foundation
import SciaTesting
import Testing
@testable import SciaCore

extension StatusMenuContext {
    /// ユーザーとハッシュタグのメニューの並びを`MenuFixture`に固定し、ほかには何も渡していない値。確かめる値だけを、あとから入れる。
    @MainActor
    static func fixture(myAccountID: String? = nil, userActions: UserMenuActions? = nil) -> StatusMenuContext {
        StatusMenuContext(
            myAccountID: myAccountID, capabilities: .mastodon, localReactionEmojis: [:], userActions: userActions, hashtagActions: nil,
            otherAccounts: [],
            userMenu: MenuFixture.user.groups, hashtagMenu: MenuFixture.hashtag.groups, otherAccountGroups: StatusMenuItem.defaultLayout.groups,
            favouriteIcon: .star, linkBrowser: .inApp
        )
    }
}

extension AccountHashtags {
    /// フォローしているハッシュタグを`followed`とするもの。ミュートとプロフィールでの紹介はない。
    /// - Parameter onLoad: フォローしているハッシュタグを読むたびに呼ぶ。
    static func fixture(followed: [String] = [], onLoad: @escaping @Sendable () -> Void = {}) -> AccountHashtags {
        let transport = RoutedTransport { request in
            guard request.url?.path() == "/api/v1/followed_tags" else { return (200, Data("[]".utf8)) }
            onLoad()
            return (200, try JSONSerialization.data(withJSONObject: followed.map { ["name": $0, "url": "https://other.example/tags/\($0)", "history": [[String: String]]()] }))
        }
        let client = MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport)
        return AccountHashtags(client: client, tasks: TaskScope(), closedReason: CancellationError(), clock: TestClock())
    }
}
