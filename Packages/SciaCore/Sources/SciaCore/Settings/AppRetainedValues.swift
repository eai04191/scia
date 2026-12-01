import Foundation

/// `AppSettings`が持つ値のうち、アプリが保持しておくだけの値（docs/settings-storage.mdの「対象」が外したもの）を、保存先のドキュメントの外に読み書きする。
/// 使う人が選んだ設定はここに足さず、保存先のドキュメントに書く。
struct AppRetainedValues: UserDefaultsWriter {
    let defaults: UserDefaults

    var userDisplayDomains: [String: String] {
        get { defaults.dictionary(forKey: Keys.userDisplayDomains) as? [String: String] ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: Keys.userDisplayDomains) }
    }

    var profilePostsFilter: ProfilePostsFilter {
        get {
            ProfilePostsFilter(
                showsReplies: defaults.object(forKey: Keys.profileShowsReplies) as? Bool ?? ProfilePostsFilter.standard.showsReplies,
                showsBoosts: defaults.object(forKey: Keys.profileShowsBoosts) as? Bool ?? ProfilePostsFilter.standard.showsBoosts
            )
        }
        nonmutating set {
            defaults.set(newValue.showsReplies, forKey: Keys.profileShowsReplies)
            defaults.set(newValue.showsBoosts, forKey: Keys.profileShowsBoosts)
        }
    }

    var appearanceSampleElements: Set<AppearanceSampleElement> {
        get { defaults.stringArray(forKey: Keys.appearanceSampleElements).map { Set($0.compactMap(AppearanceSampleElement.init(rawValue:))) } ?? AppearanceSampleElement.defaultSelection }
        nonmutating set { defaults.set(newValue.map(\.rawValue).sorted(), forKey: Keys.appearanceSampleElements) }
    }

    // MARK: アカウントごとの値

    var switchTabItems: [String: TabItem] {
        accountValues(named: Keys.switchTabItem).compactMapValues { ($0 as? String).flatMap(TabItem.init(rawValue:)) }
    }

    func setSwitchTabItem(_ item: TabItem, for account: String) {
        defaults.set(item.rawValue, forKey: AccountScopedDefaults.key(Keys.switchTabItem, account: account))
    }

    var shownTabItems: [String: TabItem] {
        accountValues(named: Keys.shownTabItem).compactMapValues { ($0 as? String).flatMap(TabItem.init(rawValue:)) }
    }

    func setShownTabItem(_ item: TabItem, for account: String) {
        defaults.set(item.rawValue, forKey: AccountScopedDefaults.key(Keys.shownTabItem, account: account))
    }

    var serverAnimationAutoplays: [String: Bool] {
        accountValues(named: Keys.serverAutoplaysAnimations).compactMapValues { $0 as? Bool }
    }

    func setServerAnimationAutoplays(_ autoplays: Bool, of account: String) {
        defaults.set(autoplays, forKey: AccountScopedDefaults.key(Keys.serverAutoplaysAnimations, account: account))
    }

    var serverMediaDisplays: [String: MediaDisplay] {
        accountValues(named: Keys.serverMediaDisplay).compactMapValues { ($0 as? String).flatMap(MediaDisplay.init(rawValue:)) }
    }

    func setServerMediaDisplay(_ display: MediaDisplay, of account: String) {
        defaults.set(display.rawValue, forKey: AccountScopedDefaults.key(Keys.serverMediaDisplay, account: account))
    }

    private func accountValues(named name: String) -> [String: Any] {
        AccountScopedDefaults.accountValues(named: name, in: defaults)
    }

    private enum Keys {
        static let userDisplayDomains = "settings.userDisplayDomains"
        static let profileShowsReplies = "settings.profileShowsReplies"
        static let profileShowsBoosts = "settings.profileShowsBoosts"
        static let appearanceSampleElements = "settings.appearanceSampleElements"
        /// `AccountScopedDefaults`で、アカウントごとのキーにする名前。
        static let switchTabItem = "switchTabItem"
        static let shownTabItem = "shownTabItem"
        static let serverAutoplaysAnimations = "serverAutoplaysAnimations"
        static let serverMediaDisplay = "serverMediaDisplay"
    }
}
