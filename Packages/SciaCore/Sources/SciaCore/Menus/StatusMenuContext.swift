/// 投稿のメニューを組むのに要る、メニューを見ているアカウントと、その設定で決まる値。`StatusMenuTree`に渡す。
/// 渡し忘れると、項目が黙って出なくなるか、使う人が変えた並びが効かなくなるので、どれにも既定値を置かない。
/// メニューを出す行や画面で決まる値（スレッドを開けるか、メディアをぼかしているかなど）は、`StatusMenuTree`のほうに置く。
@MainActor
public struct StatusMenuContext {
    /// 自分のアカウントのID。分からないタイムラインではnilで、自分の投稿でだけ出る項目と、ブーストに関わる項目を出さない。
    public var myAccountID: String?
    /// サーバーの、Mastodonにない機能の有無。絵文字のリアクションと引用の項目を、出すか、有効にするかを決める。
    public var capabilities: ServerCapabilities
    /// ログインしているサーバーのカスタム絵文字を、ショートコードで引くもの。リアクションに画像のURLを付けないサーバーで、行に出している画像と同じ絵文字を「カスタム絵文字」に並べるのに使う。
    public var localReactionEmojis: [String: CustomEmoji]
    /// ユーザーのメニューの、メンション、ハンドルをコピー、関係の項目を組むもの。nilなら、これらの項目を出さない。
    public var userActions: UserMenuActions?
    /// ハッシュタグのメニューの、ミュートなどの自分の状態を読んで変えるもの。nilなら、それらの項目を出さない。
    public var hashtagActions: HashtagMenuActions?
    /// 「別のアカウントで」に並べる、ログインしているほかのアカウント。空なら項目を出さない。
    public var otherAccounts: [OtherAccount]
    /// 「別のアカウントで」の中の、そのアカウントのハッシュタグのフォロー、ミュート、プロフィールでの紹介を読んで変えるもの。nilを返したら、それらの項目を出さない。
    /// アカウントはウィンドウをまたいで共有するが、済んだことと失敗は操作したウィンドウに出すので、メニューを出す側が渡す。
    /// 開いてから投稿を探したときは、見つけたあとに呼ぶ。探している間にメニューを閉じても呼ぶので、メニューと一緒に捨てるものを中で使わない。
    public var otherAccountHashtagActions: @MainActor (OtherAccount) -> HashtagMenuActions?

    /// ユーザーのメニューのサブメニューの並び。
    var userMenu: MenuLayout<UserMenuItem>.Groups
    /// ハッシュタグのメニューのサブメニューの並び。
    var hashtagMenu: MenuLayout<HashtagMenuItem>.Groups
    /// 「別のアカウントで」の中の並び。
    var otherAccountGroups: MenuLayout<StatusMenuItem>.Groups
    var favouriteIcon: FavouriteIcon
    /// 開く場所の設定。メニューを組むときの値で決める。
    var linkBrowser: LinkBrowser
}

extension StatusMenuContext {
    /// - Parameter settings: メニューを見ているアカウントの設定。サブメニューの並び、お気に入りのアイコン、リンクを開く場所を、ここから取る。
    public init(
        settings: AppSettings,
        myAccountID: String?,
        capabilities: ServerCapabilities,
        localReactionEmojis: [String: CustomEmoji],
        userActions: UserMenuActions?,
        hashtagActions: HashtagMenuActions?,
        otherAccounts: [OtherAccount],
        otherAccountHashtagActions: @escaping @MainActor (OtherAccount) -> HashtagMenuActions?
    ) {
        self.init(
            myAccountID: myAccountID,
            capabilities: capabilities,
            localReactionEmojis: localReactionEmojis,
            userActions: userActions,
            hashtagActions: hashtagActions,
            otherAccounts: otherAccounts,
            otherAccountHashtagActions: otherAccountHashtagActions,
            userMenu: settings.userMenuLayout.submenuGroups(actions: settings.userActions),
            hashtagMenu: settings.hashtagMenuLayout.submenuGroups(actions: settings.hashtagActions),
            otherAccountGroups: settings.statusMenuLayout.submenuGroups(actions: settings.statusActions),
            favouriteIcon: GlobalAppearance(AppearanceSource(settings: settings)).favouriteIcon,
            linkBrowser: settings.linkBrowser
        )
    }
}
