import Foundation

/// 設定の画面に何を、どの順で、どんな名前で並べるか。どのUIも同じ並びと名前にするため、UIはセクションと行を上から順に描くだけにする。
/// 行の形（スイッチ、選択、値の行）と、分類の行に添えるアイコンと色は、UIが決める。
public struct SettingsSection: Hashable, Sendable {
    public var header: String?
    /// セクションの下の説明。Markdownのリンクを含むことがある。
    public var footer: String?
    public var rows: [SettingsRow]

    public init(header: String? = nil, footer: String? = nil, rows: [SettingsRow]) {
        self.header = header
        self.footer = footer
        self.rows = rows
    }
}

public enum SettingsRow: Hashable, Sendable {
    /// ほかの設定の画面へ入る行。行の名前は`SettingsPage.rowTitle`。
    case page(SettingsPage)
    /// その場で値を変えるか、値を見せる行。
    case item(SettingsItem)

    public var title: String {
        switch self {
        case .page(let page): page.rowTitle
        case .item(let item): item.title
        }
    }
}

/// 設定の画面に並べる、画面へ入る行のほかの行。値は`AppSettings`の同じ名前の設定で、選択肢の名前は値の型の`title`にある。
public enum SettingsItem: String, CaseIterable, Hashable, Sendable {
    // 表示
    /// `AppSettings.accentColor`。選択肢は`AccentColorChoice`。
    case accentColor
    /// `AppSettings.insertionMotion`。選択肢は`InsertionMotion`。
    case insertionMotion
    /// `AppSettings.showsStatusBarTicker`。画面の上端に通知を流す場所のないUIでは、オフにして無効にするか、行を出さない。
    case statusBarTicker

    // 操作
    /// `AppSettings.linkBrowser`。選択肢は`LinkBrowser`。
    case linkBrowser
    /// `AppSettings.inAppBrowserHeight`と`opensInAppBrowserFullScreen`。値を選ぶのは別の画面で、行には今の値を出す。
    case inAppBrowserHeight
    /// `AppSettings.reblogVisibility`。選択肢は`ReblogVisibility`。
    case reblogVisibility

    // 作成
    /// `AppSettings.composeBarIdle`。選択肢は`ComposeBarIdle`。
    case composeBarIdle
    /// `AppSettings.imageUploadSize`。選択肢は`ImageUploadSize`。
    case imageUploadSize
    /// `AppSettings.videoUploadSize`。選択肢は`VideoUploadSize`。
    case videoUploadSize

    // メディア
    /// `AppSettings.mediaDynamicRange`。選択肢は`MediaDynamicRange`。
    case mediaDynamicRange
    /// `AppSettings.viewerMediaDynamicRange`。選択肢は`MediaDynamicRange`。
    case viewerMediaDynamicRange
    /// `AppSettings.usesOriginalThumbnailsOnExpensiveNetwork`。
    case originalThumbnailsOnExpensiveNetwork
    /// `AppSettings.ignoresUselessAltText`。
    case ignoresUselessAltText
    /// `AppSettings.loadsUnfetchedMediaFromOrigin`。
    case unfetchedMediaFromOrigin

    // プロフィール
    /// `AppSettings.profileNoteLength`。選択肢は`ProfileNoteLength`。
    case profileNoteLength
    /// `AppSettings.separatesProfilePinned`。
    case profilePinned
    /// `AppSettings.showsProfileFeaturedTags`。
    case profileFeaturedTags
    /// `AppSettings.showsProfileEndorsements`。
    case profileEndorsements
    /// `AppSettings.usesDynamicProfileAccent`。
    case dynamicProfileAccent

    // リンク先の読み込み
    /// `AppSettings.expandsXPosts`。
    case expandsXPosts

    // 情報。値はUIがビルドの情報から出す。
    case version
    case build
    case branch
    case commit
    case builtAt
    /// リポジトリを開くリンク。行き先は`Config/app-info.json`の値で、UIが持つ。
    case sourceCode
    /// プライバシーポリシーを開くリンク。行き先は`Config/app-info.json`の値で、UIが持つ。
    case privacyPolicy

    public var title: String {
        switch self {
        case .accentColor: String(localized: "アクセントカラー", bundle: .module)
        case .insertionMotion: String(localized: "最上部での新着の挿入", bundle: .module)
        case .statusBarTicker: String(localized: "通知をステータスバーに流す", bundle: .module)
        case .linkBrowser: String(localized: "開く場所", bundle: .module)
        case .inAppBrowserHeight: String(localized: "シートの高さ", bundle: .module)
        case .reblogVisibility: String(localized: "公開範囲", bundle: .module)
        case .composeBarIdle: String(localized: "書いていないとき", bundle: .module)
        case .imageUploadSize: String(localized: "画像", bundle: .module)
        case .videoUploadSize: String(localized: "動画", bundle: .module)
        case .mediaDynamicRange: String(localized: "アプリ", bundle: .module)
        case .viewerMediaDynamicRange: String(localized: "ビューア", bundle: .module)
        case .originalThumbnailsOnExpensiveNetwork: String(localized: "高画質のサムネイル", bundle: .module)
        case .ignoresUselessAltText: String(localized: "仮の代替テキストを無視", bundle: .module)
        case .unfetchedMediaFromOrigin: String(localized: "投稿元から自動で読み込む", bundle: .module)
        case .profileNoteLength: String(localized: "自己紹介", bundle: .module)
        case .profilePinned: String(localized: "固定された投稿を分けて表示", bundle: .module)
        case .profileFeaturedTags: String(localized: "注目のハッシュタグを表示", bundle: .module)
        case .profileEndorsements: String(localized: "紹介しているユーザーを表示", bundle: .module)
        case .dynamicProfileAccent: String(localized: "アバターのカラーに合わせる", bundle: .module)
        case .expandsXPosts: String(localized: "Xの投稿を展開", bundle: .module)
        case .version: String(localized: "バージョン", bundle: .module)
        case .build: String(localized: "ビルド", bundle: .module)
        case .branch: String(localized: "ブランチ", bundle: .module)
        case .commit: "commit"
        case .builtAt: String(localized: "ビルド日時", bundle: .module)
        case .sourceCode: String(localized: "ソースコード", bundle: .module)
        case .privacyPolicy: String(localized: "プライバシーポリシー", bundle: .module)
        }
    }
}

extension SettingsItem {
    /// `settings`で、この行を設定の画面に出すか。シートの高さは、リンクをアプリ内のSafariのシートで開くときだけ使う。
    @MainActor
    public func isShown(in settings: AppSettings) -> Bool {
        switch self {
        case .inAppBrowserHeight: settings.linkBrowser == .inApp
        default: true
        }
    }

    @MainActor
    public static func inAppBrowserHeightValue(in settings: AppSettings) -> String {
        settings.opensInAppBrowserFullScreen ? String(localized: "全画面", bundle: .module, comment: "アプリ内のSafariの高さの行に出す今の値。") : settings.inAppBrowserHeight.title
    }
}

extension SettingsPage {
    public static let rootTitle = String(localized: "設定", bundle: .module, comment: "設定のトップ画面のタイトル。")

    /// 設定のトップの画面。最初のセクションは、選んでいるアカウントのための設定で、見出しにそのアカウントのハンドルを出す。
    public static func rootSections(handle: String) -> [SettingsSection] {
        [
            SettingsSection(header: handle, rows: [.page(.account), .page(.tabs)]),
            SettingsSection(rows: [.page(.accountManagement)]),
            SettingsSection(rows: [.page(.presets)]),
            SettingsSection(rows: [.page(.display), .page(.interaction), .page(.compose), .page(.appIcon)]),
            SettingsSection(rows: [.page(.storage), .page(.about)]),
        ]
    }

    /// この画面のコンポーネントが読む外観の項目。所有者に従う項目の行を出す（docs/appearance.mdの「設定の画面の作り方」）。
    @MainActor
    public var appearanceReads: (any AppearanceReads.Type)? {
        switch self {
        case .profile: ProfileAppearance.self
        default: nil
        }
    }

    /// - Parameter isRightToLeft: 右から左へ書く言語で描いている。スワイプの向きの名前を入れ替える。
    public func title(isRightToLeft: Bool = false) -> String {
        switch self {
        case .display: String(localized: "表示", bundle: .module, comment: "画面のタイトル。")
        case .interaction: String(localized: "操作", bundle: .module, comment: "画面のタイトル。")
        case .compose: String(localized: "作成", bundle: .module, comment: "画面のタイトル。")
        case .media: String(localized: "メディア", bundle: .module, comment: "画面のタイトル。")
        case .profile: String(localized: "プロフィール", bundle: .module, comment: "画面のタイトル。")
        case .about: String(localized: "情報", bundle: .module, comment: "画面のタイトル。")
        case .appIcon: String(localized: "アプリのアイコン", bundle: .module, comment: "画面のタイトル。")
        case .presets: String(localized: "プリセット", bundle: .module, comment: "画面のタイトル。")
        case .accountPreset: String(localized: "アカウントのプリセット", bundle: .module, comment: "画面のタイトル。")
        case .appPreset: String(localized: "アプリのプリセット", bundle: .module, comment: "画面のタイトル。")
        case .presetEditor: String(localized: "プリセットを編集", bundle: .module, comment: "画面のタイトル。")
        case .presetComparison: SettingsTexts.Presets.compare
        case .presetManagement: SettingsTexts.Presets.manage
        case .appearance: String(localized: "投稿", bundle: .module, comment: "画面のタイトル。")
        case .globalAppearance: String(localized: "全体", bundle: .module, comment: "画面のタイトル。")
        case .notificationAppearance: String(localized: "通知", bundle: .module, comment: "画面のタイトル。")
        case .quoteAppearance: String(localized: "引用", bundle: .module, comment: "画面のタイトル。")
        case .linkLoading: String(localized: "リンク先の読み込み", bundle: .module, comment: "画面のタイトル。")
        case .autoTranslation: String(localized: "自動翻訳", bundle: .module, comment: "画面のタイトル。")
        case .customEmojis: String(localized: "表示を変更したカスタム絵文字", bundle: .module, comment: "画面のタイトル。")
        case .userDisplays: String(localized: "表示を変更したユーザー", bundle: .module, comment: "画面のタイトル。")
        case .tabs: String(localized: "タブ", bundle: .module, comment: "画面のタイトル。")
        case .account: String(localized: "アカウント", bundle: .module, comment: "画面のタイトル。")
        case .accountManagement: String(localized: "アカウントを管理", bundle: .module, comment: "画面のタイトル。")
        case .statusActions: String(localized: "投稿", bundle: .module, comment: "画面のタイトル。")
        case .quotedStatusActions: String(localized: "引用の投稿", bundle: .module, comment: "画面のタイトル。")
        case .notificationActions: String(localized: "通知", bundle: .module, comment: "画面のタイトル。")
        case .userActions: String(localized: "ユーザー", bundle: .module, comment: "画面のタイトル。")
        case .linkActions: String(localized: "リンク", bundle: .module, comment: "画面のタイトル。")
        case .externalPostActions: String(localized: "ほかのサービスの投稿", bundle: .module, comment: "画面のタイトル。")
        case .hashtagActions: String(localized: "ハッシュタグ", bundle: .module, comment: "画面のタイトル。")
        case .mediaActions: String(localized: "メディア", bundle: .module, comment: "画面のタイトル。")
        case .reactionActions: String(localized: "リアクション", bundle: .module, comment: "画面のタイトル。")
        case .statusMenu: String(localized: "投稿のメニュー", bundle: .module, comment: "画面のタイトル。")
        case .statusActionBar: String(localized: "アクションバー", bundle: .module, comment: "画面のタイトル。")
        case .statusLeadingSwipe: PostSwipeSide.leading.title(isRightToLeft: isRightToLeft)
        case .statusTrailingSwipe: PostSwipeSide.trailing.title(isRightToLeft: isRightToLeft)
        case .userMenu: String(localized: "ユーザーのメニュー", bundle: .module, comment: "画面のタイトル。")
        case .linkMenu: String(localized: "リンクのメニュー", bundle: .module, comment: "画面のタイトル。")
        case .externalPostMenu: String(localized: "ほかのサービスの投稿のメニュー", bundle: .module, comment: "画面のタイトル。")
        case .profileTextMenu: String(localized: "プロフィールの文章のメニュー", bundle: .module, comment: "画面のタイトル。")
        case .customEmojiMenu: String(localized: "カスタム絵文字のメニュー", bundle: .module, comment: "画面のタイトル。")
        case .hashtagMenu: String(localized: "ハッシュタグのメニュー", bundle: .module, comment: "画面のタイトル。")
        case .mediaMenu: String(localized: "メディアのメニュー", bundle: .module, comment: "画面のタイトル。")
        case .reactionMenu: String(localized: "リアクションのメニュー", bundle: .module, comment: "画面のタイトル。")
        case .composeTools: String(localized: "投稿欄のボタン", bundle: .module, comment: "画面のタイトル。")
        case .connection: String(localized: "接続の状態", bundle: .module, comment: "画面のタイトル。")
        case .connectionTimelines: String(localized: "受信中のタイムライン", bundle: .module, comment: "画面のタイトル。")
        case .storage: String(localized: "ストレージ", bundle: .module, comment: "画面のタイトル。")
        case .viewedMediaCache: StorageBreakdown.Category.mediaFiles.title
        case .prefetchedMediaCache: StorageBreakdown.Category.mediaPrefetch.title
        case .licenses: String(localized: "ライセンス", bundle: .module, comment: "画面のタイトル。")
        case .acknowledgments: String(localized: "謝辞", bundle: .module, comment: "画面のタイトル。")
        }
    }

    public func rowTitle(isRightToLeft: Bool = false) -> String {
        switch self {
        case .statusMenu, .userMenu, .linkMenu, .externalPostMenu, .hashtagMenu, .mediaMenu, .reactionMenu: String(localized: "メニュー", bundle: .module, comment: "親の画面の行に出す名前。親の画面で何の設定か分かるものは、画面のタイトルより短く書く。")
        case .profileTextMenu: String(localized: "プロフィールの文章", bundle: .module, comment: "親の画面の行に出す名前。親の画面で何の設定か分かるものは、画面のタイトルより短く書く。")
        case .customEmojiMenu: String(localized: "カスタム絵文字", bundle: .module, comment: "親の画面の行に出す名前。親の画面で何の設定か分かるものは、画面のタイトルより短く書く。")
        case .viewedMediaCache: String(localized: "表示済み", bundle: .module, comment: "親の画面の行に出す名前。親の画面で何の設定か分かるものは、画面のタイトルより短く書く。")
        case .prefetchedMediaCache: String(localized: "先読み", bundle: .module, comment: "親の画面の行に出す名前。親の画面で何の設定か分かるものは、画面のタイトルより短く書く。")
        default: title(isRightToLeft: isRightToLeft)
        }
    }

    public var title: String { title() }
    public var rowTitle: String { rowTitle() }

    /// プリセットの値を変える画面か。「表示」「操作」「作成」と、その中の画面。プリセットに含めない値だけを並べる画面は除く。
    public var changesPresetValues: Bool {
        guard self != .customEmojis, self != .userDisplays, let first = path.first else { return false }
        return [.display, .interaction, .compose].contains(first)
    }

    /// 画面に並べるセクション。並びが決まっている画面だけが返す。
    /// 「外観」の「投稿」「引用」「全体」（`appearance`、`quoteAppearance`、`globalAppearance`）は`AppearancePage`に、「通知」（`notificationAppearance`）は`NotificationAppearancePage`に、
    /// 対象の操作の画面は`ObjectActionsScreen`に、項目を並べ替える画面は`MenuLayout`に、ストレージは`StorageBreakdown`と`StorageRemoveTarget`にある。
    /// プリセットの画面はdocs/preset.mdの「設定の画面」に、自動翻訳はdocs/auto-translation.mdに、「表示を変更したカスタム絵文字」はdocs/animated-custom-emoji.mdの「絵文字ごとの描き方」にある。
    ///
    /// 「接続の状態」（`connection`）は、サーバーとバージョン、ストリーミングと受信中のタイムライン、レート制限、使っていない機能と送れない画像の形式、最近のエラー、読めなかった項目の順に、セクションを分けて並べる。
    /// 受信中のタイムライン、使っていない機能と画像の形式、最近のエラーは、ないときは出さず、レート制限の説明は止めているときだけ出す。開いている間は1秒ごとに再読み込みする。
    ///
    /// 「受信中のタイムライン」（`connectionTimelines`）は`ConnectionDiagnostics.streamingSubscriptions`の順に並べる。
    /// 「表示を変更したユーザー」（`userDisplays`）は、プリセットに含まれないことの説明を先頭に置き、変えた人をハンドルの順に並べる。
    /// 「ライセンス」と「謝辞」は`Config/app-info.json`から作る`AppInfo`の`licenses`と`acknowledgmentSections`の順に並べる。
    ///
    /// UIが出せない行（OSのバージョンで使えない自動翻訳など）は、UIが除く。除いて空になったセクションは出さない。
    public var sections: [SettingsSection]? {
        switch self {
        case .display:
            [
                SettingsSection(header: String(localized: "外観", bundle: .module), rows: [.page(.globalAppearance), .page(.appearance), .page(.notificationAppearance), .page(.quoteAppearance), .page(.media), .page(.profile), .item(.accentColor)]),
                SettingsSection(footer: String(localized: "“自動”では“視差効果を減らす”がオンのときはアニメーションしません。", bundle: .module), rows: [.item(.insertionMotion)]),
                SettingsSection(rows: [.item(.statusBarTicker)]),
                SettingsSection(rows: [.page(.linkLoading), .page(.autoTranslation)]),
                SettingsSection(rows: [.page(.customEmojis), .page(.userDisplays)]),
            ]
        case .interaction:
            [
                SettingsSection(rows: [
                    .page(.statusActions), .page(.quotedStatusActions), .page(.notificationActions), .page(.userActions), .page(.linkActions),
                    .page(.externalPostActions), .page(.hashtagActions), .page(.mediaActions), .page(.reactionActions), .page(.profileTextMenu), .page(.customEmojiMenu),
                ]),
                SettingsSection(header: String(localized: "リンク", bundle: .module), rows: [.item(.linkBrowser), .item(.inAppBrowserHeight)]),
                SettingsSection(header: String(localized: "ブースト", bundle: .module), rows: [.item(.reblogVisibility)]),
            ]
        case .compose:
            [
                SettingsSection(rows: [.item(.composeBarIdle), .page(.composeTools)]),
                SettingsSection(header: String(localized: "送信前に縮小", bundle: .module), rows: [.item(.imageUploadSize), .item(.videoUploadSize)]),
            ]
        case .media:
            [
                SettingsSection(header: String(localized: "HDRのメディアの明るさ", bundle: .module), rows: [.item(.mediaDynamicRange), .item(.viewerMediaDynamicRange)]),
                SettingsSection(header: String(localized: "モバイル通信", bundle: .module), rows: [.item(.originalThumbnailsOnExpensiveNetwork)]),
                SettingsSection(footer: String(localized: "投稿したアプリが自動で付けたと思われる説明にならない代替テキストをないものとして扱います。", bundle: .module), rows: [.item(.ignoresUselessAltText)]),
                // 送り先と通信のきっかけを、オンにする前に読めるように書く。「Xの投稿を展開」と同じく、オンにするときに確認は重ねない。
                SettingsSection(
                    footer: String(localized: "サーバーに保存されていないメディアをタイムラインに表示したときに、投稿元のサーバーから自動で読み込みます。", bundle: .module),
                    rows: [.item(.unfetchedMediaFromOrigin)]
                ),
            ]
        case .profile:
            [
                SettingsSection(rows: [.item(.profileNoteLength)]),
                SettingsSection(rows: [.item(.profilePinned), .item(.profileFeaturedTags), .item(.profileEndorsements)]),
                SettingsSection(rows: [.item(.dynamicProfileAccent)]),
            ]
        case .linkLoading:
            // 送り先、届くもの、通信のきっかけを、オンにする前に読めるように書く。同意はこの説明で取り、オンにするときに確認は重ねない（docs/link-card.md）。
            [SettingsSection(footer: String(localized: """
            Xの投稿へのリンクを引用のように表示します。

            オンにすると、Xの投稿へのリンクを含む投稿を表示するたびにfxtwitter（Sciaと無関係な外部サービス）へ問い合わせ、アバターやメディアをXから読み込みます。IPアドレスや表示した投稿がfxtwitterとXに伝わり、通信量も増えます。

            [fxtwitterのプライバシーについて](https://docs.fxembed.com/guide/faq/)
            """, bundle: .module), rows: [.item(.expandsXPosts)])]
        case .about:
            [
                SettingsSection(rows: [.item(.version), .item(.build), .item(.branch), .item(.commit), .item(.builtAt)]),
                SettingsSection(rows: [.page(.connection), .page(.licenses), .page(.acknowledgments)]),
                SettingsSection(rows: [.item(.sourceCode), .item(.privacyPolicy)]),
            ]
        case .appIcon, .appearance, .globalAppearance, .notificationAppearance, .quoteAppearance, .autoTranslation, .customEmojis, .userDisplays, .tabs, .account, .accountManagement, .statusActions, .quotedStatusActions, .notificationActions,
             .userActions, .linkActions, .externalPostActions, .hashtagActions, .mediaActions, .reactionActions, .statusMenu, .statusActionBar,
             .statusLeadingSwipe, .statusTrailingSwipe, .userMenu, .linkMenu, .externalPostMenu, .profileTextMenu, .customEmojiMenu, .hashtagMenu, .mediaMenu, .reactionMenu,
             .composeTools, .connection, .connectionTimelines, .storage, .viewedMediaCache, .prefetchedMediaCache, .licenses, .acknowledgments,
             .presets, .appPreset, .accountPreset, .presetManagement, .presetEditor, .presetComparison:
            nil
        }
    }
}

/// 投稿のどちらの側のスワイプか。先頭の側は右にスワイプ、末尾の側は左にスワイプで出す（右から左へ書く言語では逆）。
public enum PostSwipeSide: Hashable, Sendable {
    case leading
    case trailing

    /// この側のボタンの並びの設定の画面。
    public var page: SettingsPage {
        switch self {
        case .leading: .statusLeadingSwipe
        case .trailing: .statusTrailingSwipe
        }
    }

    /// この側のボタンの並び。
    @MainActor
    public func layout(in settings: AppSettings) -> MenuLayout<PostSwipeItem> {
        switch self {
        case .leading: settings.postLeadingSwipeLayout
        case .trailing: settings.postTrailingSwipeLayout
        }
    }

    public func title(isRightToLeft: Bool) -> String {
        switch (self, isRightToLeft) {
        case (.leading, false), (.trailing, true): String(localized: "右にスワイプ", bundle: .module, comment: "iOSのメールの「スワイプオプション」と同じ名前。先頭の側は、左から右へ書く言語では右にスワイプして出す。")
        default: String(localized: "左にスワイプ", bundle: .module, comment: "iOSのメールの「スワイプオプション」と同じ名前。先頭の側は、左から右へ書く言語では右にスワイプして出す。")
        }
    }
}

extension MenuLayout where Item == PostSwipeItem {
    /// 投稿の操作の画面の、スワイプの行の値。割り当てた項目の名前を並べる。
    public var swipeSummary: TextLists.ItemList {
        swipeItems.isEmpty ? TextLists.ItemList(single: String(localized: "なし", bundle: .module)) : TextLists.items(swipeItems.map(\.title))
    }
}

/// 1つの対象の操作の画面（`statusActions`など）に並べるもの。決まりはdocs/object-actions.mdの「設定画面」にある。
///
/// 上から、タップと長押しの選択のセクション、メニューとアクションバーの並びの画面へ入るセクション、左右のスワイプのセクション、スイッチのセクションを並べる。持たないセクションは出さない。
/// 選択は、先頭の欄に「メニューを開く」、その対象の主な操作（`ObjectActionItem.primaryItem`）、アクションバーを持つ対象では「アクションバーを開く」を、
/// 次の欄に残りのメニューの項目を、既定の並び（`MenuItemKind.defaultLayout`）の順で、メニューと同じ名前とアイコンで並べる。
public struct ObjectActionsScreen: Hashable, Sendable {
    public static let tapTitle = String(localized: "タップ", bundle: .module)
    public static let longPressTitle = String(localized: "長押し", bundle: .module)
    public static let openMenuTitle = String(localized: "メニューを開く", bundle: .module)
    public static let openMenuSymbolName = "contextualmenu.and.cursorarrow"
    public static let toggleHeader = String(localized: "アクションバーを表示している投稿のメニュー", bundle: .module, comment: "スイッチのセクションの見出し。")

    /// 画面。
    public let page: SettingsPage
    /// この対象のメニューの並びの画面。引用の投稿と通知は投稿のメニューを出し、自分のメニューを持たないのでnil。
    public let menu: SettingsPage?
    /// アクションバーのボタンの並びの画面。アクションバーを出せる対象（投稿）だけが持ち、持つ対象では「アクションバーを開く」も選べる。
    public let actionBar: SettingsPage?
    /// 左右のスワイプの並びの画面へ入る行。投稿だけが持つ。
    public let swipes: [PostSwipeSide]
    /// スイッチのセクション。投稿では、アクションバーを出している投稿のメニューに何を出すかを置く。
    public let toggles: [Toggle]

    public enum Toggle: String, CaseIterable, Hashable, Sendable {
        /// `AppSettings.showsActionBarItemsInMenu`。
        case actionBarItemsInMenu
        /// `AppSettings.showsActionBarLongPressItemsInMenu`。
        case actionBarLongPressItemsInMenu

        public var title: String {
            switch self {
            case .actionBarItemsInMenu: String(localized: "アクションバーにある項目を表示", bundle: .module)
            case .actionBarLongPressItemsInMenu: String(localized: "ブーストとお気に入りの長押しの項目を表示", bundle: .module)
            }
        }
    }

    public func noMenuFooter() -> String {
        String(localized: "タップでも長押しでもメニューを開かないため、\(page.title)のメニューにしかない操作は使えません。", bundle: .module, comment: "タップにも長押しにもメニューを選んでいないときに、選択のセクションの下に出す説明。")
    }

    /// `page`の画面に並べるもの。対象の操作の画面でなければnil。
    public init?(_ page: SettingsPage) {
        switch page {
        case .statusActions:
            self.init(page: page, menu: .statusMenu, actionBar: .statusActionBar, swipes: [.leading, .trailing], toggles: [.actionBarItemsInMenu, .actionBarLongPressItemsInMenu])
        case .quotedStatusActions, .notificationActions: self.init(page: page, menu: nil)
        case .userActions: self.init(page: page, menu: .userMenu)
        case .linkActions: self.init(page: page, menu: .linkMenu)
        case .externalPostActions: self.init(page: page, menu: .externalPostMenu)
        case .hashtagActions: self.init(page: page, menu: .hashtagMenu)
        case .reactionActions: self.init(page: page, menu: .reactionMenu)
        case .mediaActions: self.init(page: page, menu: .mediaMenu)
        default: return nil
        }
    }

    private init(page: SettingsPage, menu: SettingsPage?, actionBar: SettingsPage? = nil, swipes: [PostSwipeSide] = [], toggles: [Toggle] = []) {
        self.page = page
        self.menu = menu
        self.actionBar = actionBar
        self.swipes = swipes
        self.toggles = toggles
    }
}

extension MediaDynamicRange {
    public var title: String {
        switch self {
        case .standard: "SDR"
        case .constrainedHigh: String(localized: "控えめなHDR", bundle: .module, comment: "設定の選択肢の名前。")
        case .high: "HDR"
        }
    }
}
