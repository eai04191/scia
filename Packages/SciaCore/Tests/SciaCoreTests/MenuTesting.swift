@testable import SciaCore

extension StatusMenuContext {
    /// ユーザーとハッシュタグのメニューの並びを`MenuFixture`に固定し、ほかには何も渡していない値。確かめる値だけを、あとから入れる。
    @MainActor
    static func fixture(myAccountID: String? = nil, userActions: UserMenuActions? = nil) -> StatusMenuContext {
        StatusMenuContext(
            myAccountID: myAccountID, capabilities: .mastodon, localReactionEmojis: [:], userActions: userActions, hashtagActions: nil,
            otherAccounts: [], otherAccountHashtagActions: { _ in nil },
            userMenu: MenuFixture.user.groups, hashtagMenu: MenuFixture.hashtag.groups, otherAccountGroups: StatusMenuItem.defaultLayout.groups,
            favouriteIcon: .star, linkBrowser: .inApp
        )
    }
}
