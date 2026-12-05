public import Foundation

/// 並びの設定画面に出す、項目の名前とアイコン。
public protocol MenuItemPresentable {
    var title: String { get }
    /// 名前だけでは同じ並びのほかの項目と見分けられないときに、名前の下に添える文字。
    var detail: String? { get }
    var symbolName: String { get }
    func symbolName(favouriteIcon: FavouriteIcon) -> String
    /// 並びの画面で、「その他」の境目の前と後ろに分けたセクションの見出しと、見出しだけでは伝わらないことを添える注記。
    /// 境目の前と後ろの項目をどこへ入れるかは、項目の種類ごとに違う。
    static var mainSectionTitle: String { get }
    static var mainSectionNote: String? { get }
    static var moreSectionTitle: String { get }
    static var moreSectionNote: String? { get }
    /// 区切り線を足せるか。
    static var supportsSeparators: Bool { get }
    /// 横並びの区切り線を足せるか。
    static var supportsRowSeparators: Bool { get }
    /// 「その他」の境目の後ろのセクションでも、横並びの区切り線が効くか。
    static var arrangesRowsInMoreSection: Bool { get }
    /// 表示する項目を1つは残すか。残すなら、最後の1つのスイッチを切れなくする。
    static var requiresVisibleItem: Bool { get }
    /// 並びの画面に、「その他」の境目の後ろのセクションを出すか。境目を持たない並び（アクションバー）では出さない。
    static var hasMoreSection: Bool { get }
}

/// 対象のメニューでは、境目より下の項目は「その他」のサブメニューに入る。
extension MenuItemPresentable {
    public func symbolName(favouriteIcon: FavouriteIcon) -> String { symbolName }
    public var detail: String? { nil }
    public static var mainSectionTitle: String { String(localized: "メニュー", bundle: .module) }
    public static var mainSectionNote: String? { nil }
    public static var moreSectionTitle: String { String(localized: "その他", bundle: .module) }
    public static var moreSectionNote: String? { nil }
    public static var supportsSeparators: Bool { true }
    public static var supportsRowSeparators: Bool { true }
    public static var arrangesRowsInMoreSection: Bool { true }
    public static var requiresVisibleItem: Bool { false }
    public static var hasMoreSection: Bool { true }
}

/// メニューの項目の中身。名前とアイコンはここから決める。
public enum MenuItemContent {
    /// URLに対する共通の項目。名前、アイコン、選択したときの動きは共通の項目のものを使う。
    case url(URLMenuAction)
    /// このメニューだけの項目。選択したときの動きは、メニューを組む側で決める。
    case own(title: String, symbolName: String)
}

/// 中身から名前とアイコンを決める項目。項目の種類ごとに、`content`の分岐を1つだけ書く。
/// 分岐に`default`を書かない。項目を足したときに、共通の項目につなぐか、独自の項目にするかをコンパイラに確かめさせるため。
public protocol MenuItemContentProviding: MenuItemPresentable {
    var content: MenuItemContent { get }
}

extension MenuItemContentProviding {
    public var title: String {
        switch content {
        case .url(let action): action.title
        case .own(let title, _): title
        }
    }

    public var symbolName: String {
        switch content {
        case .url(let action): action.symbolName
        case .own(_, let symbolName): symbolName
        }
    }

    /// 共通の項目なら、その項目。
    public var urlAction: URLMenuAction? {
        if case .url(let action) = content { action } else { nil }
    }
}

extension StatusMenuItem: MenuItemContentProviding {
    public func symbolName(favouriteIcon: FavouriteIcon) -> String {
        switch self {
        case .favourite: favouriteIcon.outline
        case .favouritedBy where favouriteIcon != .star: favouriteIcon.fill
        default: symbolName
        }
    }

    public var content: MenuItemContent {
        switch self {
        case .openThread: .own(title: String(localized: "スレッドを開く", bundle: .module), symbolName: "text.bubble")
        case .reply: .own(title: String(localized: "返信", bundle: .module), symbolName: "arrowshape.turn.up.left")
        case .favourite: .own(title: String(localized: "お気に入り", bundle: .module), symbolName: "star")
        case .reblog: .own(title: String(localized: "ブースト", bundle: .module), symbolName: "arrow.2.squarepath")
        case .bookmark: .own(title: String(localized: "ブックマーク", bundle: .module), symbolName: "bookmark")
        case .quote: .own(title: String(localized: "引用", bundle: .module), symbolName: "quote.bubble")
        case .emojiReaction: .own(title: String(localized: "リアクション", bundle: .module), symbolName: "face.smiling")
        case .reblogWithVisibility: .own(title: String(localized: "公開範囲を選んでブースト", bundle: .module), symbolName: "arrow.2.squarepath")
        case .otherAccounts: .own(title: String(localized: "別のアカウントで", bundle: .module), symbolName: "person.2")
        case .pin: .own(title: String(localized: "プロフィールに固定", bundle: .module), symbolName: "pin")
        case .muteConversation: .own(title: String(localized: "会話をミュート", bundle: .module), symbolName: "bell.slash")
        case .copyLink: .url(.copyLink)
        case .copyText: .own(title: String(localized: "テキストをコピー", bundle: .module), symbolName: "doc.on.doc")
        case .selectText: .own(title: String(localized: "テキストを選択", bundle: .module), symbolName: "character.cursor.ibeam")
        case .share: .url(.share)
        case .select: .own(title: String(localized: "選択", bundle: .module), symbolName: "checkmark.circle")
        case .openInBrowser: .url(.openInBrowser)
        case .openInDefaultBrowser: .url(.openInDefaultBrowser)
        case .openInAppSafari: .url(.openInAppSafari)
        case .editHistory: .own(title: String(localized: "編集履歴", bundle: .module), symbolName: "clock.arrow.circlepath")
        case .favouritedBy: .own(title: String(localized: "お気に入りした人", bundle: .module), symbolName: "star.circle")
        case .rebloggedBy: .own(title: String(localized: "ブーストした人", bundle: .module), symbolName: "arrow.2.circlepath.circle")
        case .quotedBy: .own(title: String(localized: "引用した投稿", bundle: .module), symbolName: "text.quote")
        case .quotePolicy: .own(title: String(localized: "引用できる人", bundle: .module), symbolName: "person.badge.shield.checkmark")
        case .revokeQuote: .own(title: String(localized: "引用を取り消す", bundle: .module), symbolName: "nosign")
        case .edit: .own(title: String(localized: "編集", bundle: .module), symbolName: "pencil")
        case .delete: .own(title: String(localized: "削除", bundle: .module), symbolName: "trash")
        case .redraft: .own(title: String(localized: "削除して再投稿", bundle: .module), symbolName: "square.and.pencil")
        case .dismissNotification: .own(title: String(localized: "通知を削除", bundle: .module), symbolName: "xmark.bin")
        case .hideMedia: .own(title: String(localized: "メディアを隠す", bundle: .module), symbolName: "eye.slash")
        case .systemTranslate: .own(title: String(localized: "翻訳", bundle: .module), symbolName: "translate")
        case .toggleTranslation: .own(title: String(localized: "原文を表示", bundle: .module), symbolName: "text.alignleft")
        case .notifyingUser: .own(title: String(localized: "通知したユーザー", bundle: .module), symbolName: "bell")
        case .author: .own(title: String(localized: "投稿したユーザー", bundle: .module), symbolName: "person.crop.circle")
        case .booster: .own(title: String(localized: "ブーストしたユーザー", bundle: .module), symbolName: "person.crop.circle.badge.plus")
        case .mentionedUsers: .own(title: String(localized: "メンションされたユーザー", bundle: .module), symbolName: "at")
        case .customEmojis: .own(title: String(localized: "カスタム絵文字", bundle: .module), symbolName: "face.smiling")
        case .apiResponse: .own(title: String(localized: "APIの応答", bundle: .module), symbolName: "curlybraces")
        case .hashtags: .own(title: String(localized: "ハッシュタグ", bundle: .module), symbolName: "number")
        case .customize: .own(title: String(localized: "カスタマイズ", bundle: .module), symbolName: "slider.horizontal.3")
        }
    }
}

extension UserMenuItem: MenuItemContentProviding {
    public var content: MenuItemContent {
        switch self {
        case .profile: .own(title: String(localized: "プロフィール", bundle: .module), symbolName: "person.crop.circle")
        case .mention: .own(title: String(localized: "メンション", bundle: .module), symbolName: "square.and.pencil")
        case .copyHandle: .own(title: String(localized: "ハンドルをコピー", bundle: .module), symbolName: "at")
        case .copyUsername: .own(title: String(localized: "ユーザー名をコピー", bundle: .module), symbolName: "person")
        case .copyServer: .own(title: String(localized: "サーバーをコピー", bundle: .module), symbolName: "server.rack")
        case .copyLink: .url(.copyLink)
        case .share: .url(.share)
        case .openInBrowser: .url(.openInBrowser)
        case .openInDefaultBrowser: .url(.openInDefaultBrowser)
        case .openInAppSafari: .url(.openInAppSafari)
        case .follow: .own(title: String(localized: "フォロー", bundle: .module), symbolName: "person.badge.plus")
        case .addToList: .own(title: String(localized: "リストに追加", bundle: .module), symbolName: "text.badge.plus")
        case .showReblogs: .own(title: String(localized: "ブーストを表示", bundle: .module), symbolName: "arrow.2.squarepath")
        case .autoTranslation: .own(title: String(localized: "自動翻訳", bundle: .module), symbolName: "translate")
        case .editDisplay: .own(title: UserDisplayTexts.edit, symbolName: "person.crop.square")
        case .notify: .own(title: String(localized: "投稿を通知", bundle: .module), symbolName: "bell")
        case .endorse: .own(title: String(localized: "プロフィールで紹介", bundle: .module), symbolName: "person.text.rectangle")
        case .note: .own(title: String(localized: "メモを追加", bundle: .module), symbolName: "note.text")
        case .mute: .own(title: String(localized: "ミュート", bundle: .module), symbolName: "speaker.slash")
        case .block: .own(title: String(localized: "ブロック", bundle: .module), symbolName: "hand.raised")
        case .blockDomain: .own(title: String(localized: "ドメインをブロック", bundle: .module), symbolName: "network.slash")
        case .report: .own(title: String(localized: "通報", bundle: .module), symbolName: "flag")
        case .otherAccounts: .own(title: String(localized: "別のアカウントで", bundle: .module), symbolName: "person.2")
        case .customize: .own(title: String(localized: "カスタマイズ", bundle: .module), symbolName: "slider.horizontal.3")
        }
    }
}

extension LinkMenuItem: MenuItemContentProviding {
    public var content: MenuItemContent {
        switch self {
        case .openInBrowser: .url(.openInBrowser)
        case .openInDefaultBrowser: .url(.openInDefaultBrowser)
        // 投稿とハッシュタグのURLはMastodonのhttpsのページだが、本文のリンクはほかのスキームもありうる。
        case .openInAppSafari: .url(.openInAppSafari)
        case .openAsProfile: .own(title: String(localized: "プロフィールとして開く", bundle: .module), symbolName: "person.crop.circle")
        case .copyLink: .url(.copyLink)
        case .share: .url(.share)
        case .customize: .own(title: String(localized: "カスタマイズ", bundle: .module), symbolName: "slider.horizontal.3")
        }
    }
}

extension ExternalPostMenuItem: MenuItemContentProviding {
    public var content: MenuItemContent {
        switch self {
        case .openInBrowser: .url(.openInBrowser)
        case .openInDefaultBrowser: .url(.openInDefaultBrowser)
        case .openInAppSafari: .url(.openInAppSafari)
        case .copyLink: .url(.copyLink)
        case .copyText: .own(title: String(localized: "テキストをコピー", bundle: .module), symbolName: "doc.on.doc")
        case .share: .url(.share)
        case .systemTranslate: .own(title: String(localized: "翻訳", bundle: .module), symbolName: "translate")
        case .toggleTranslation: .own(title: String(localized: "原文を表示", bundle: .module), symbolName: "text.alignleft")
        case .customize: .own(title: String(localized: "カスタマイズ", bundle: .module), symbolName: "slider.horizontal.3")
        }
    }
}

extension ProfileTextMenuItem: MenuItemContentProviding {
    public var content: MenuItemContent {
        switch self {
        case .copyText: .own(title: String(localized: "テキストをコピー", bundle: .module), symbolName: "doc.on.doc")
        case .copyLabel: .own(title: String(localized: "ラベルをコピー", bundle: .module), symbolName: "tag")
        case .systemTranslate: .own(title: String(localized: "翻訳", bundle: .module), symbolName: "translate")
        case .customEmojis: .own(title: String(localized: "カスタム絵文字", bundle: .module), symbolName: "face.smiling")
        case .customize: .own(title: String(localized: "カスタマイズ", bundle: .module), symbolName: "slider.horizontal.3")
        }
    }
}

extension HashtagMenuItem: MenuItemContentProviding {
    public var content: MenuItemContent {
        switch self {
        case .timeline: .own(title: String(localized: "すべての投稿", bundle: .module), symbolName: "number")
        case .follow: .own(title: String(localized: "フォロー", bundle: .module), symbolName: "plus.circle")
        case .mute: .own(title: String(localized: "ミュート", bundle: .module), symbolName: "speaker.slash")
        case .feature: .own(title: String(localized: "プロフィールで紹介", bundle: .module), symbolName: "person.text.rectangle")
        case .accountStatuses: .own(title: String(localized: "投稿したユーザーの投稿", bundle: .module), symbolName: "person.crop.square")
        case .addToCompose: .own(title: String(localized: "投稿欄に追加", bundle: .module), symbolName: "square.and.pencil")
        case .openInBrowser: .url(.openInBrowser)
        case .openInDefaultBrowser: .url(.openInDefaultBrowser)
        case .openInAppSafari: .url(.openInAppSafari)
        case .copyLink: .url(.copyLink)
        case .share: .url(.share)
        case .customize: .own(title: String(localized: "カスタマイズ", bundle: .module), symbolName: "slider.horizontal.3")
        }
    }
}

/// 投稿、ユーザー、リンク、ハッシュタグのメニューに共通の、ページのURLに対する項目。
/// どのメニューに置くかはメニューごとの項目のリストで決め、ここでは名前とアイコンと、有効かどうかと、開く項目がどこで開くかをそろえる。
public enum URLMenuAction: Sendable {
    case copyLink
    case share
    /// 開く場所の設定に従って開く。リンクをタップしたときと同じ。
    case openInBrowser
    /// 開く場所の設定にかかわらず、既定のブラウザで開く。
    case openInDefaultBrowser
    /// 開く場所の設定にかかわらず、アプリ内のSafariで開く。
    case openInAppSafari

    public var title: String {
        switch self {
        case .copyLink: String(localized: "リンクをコピー", bundle: .module)
        case .share: String(localized: "共有", bundle: .module)
        case .openInBrowser: String(localized: "ブラウザで開く", bundle: .module)
        case .openInDefaultBrowser: String(localized: "デフォルトのブラウザで開く", bundle: .module)
        case .openInAppSafari: String(localized: "アプリ内のSafariで開く", bundle: .module)
        }
    }

    public var symbolName: String {
        switch self {
        case .copyLink: "link"
        case .share: "square.and.arrow.up"
        case .openInBrowser: "safari"
        case .openInDefaultBrowser: "arrow.up.forward.app"
        case .openInAppSafari: "rectangle.bottomhalf.inset.filled"
        }
    }

    private static func inAppBrowser(following setting: LinkBrowser) -> LinkBrowser {
        setting == .inAppFullScreen ? .inAppFullScreen : .inApp
    }

    /// 開く項目で`url`を開く場所。その場所で開けなければnil。
    public func browser(for url: URL, following setting: LinkBrowser) -> LinkBrowser? {
        switch self {
        case .openInBrowser: setting.browser(for: url)
        case .openInDefaultBrowser: .external
        // アプリ内のSafariは、httpとhttps以外のURLを渡すと例外で落ちる。黙って既定のブラウザで開くと選んだ場所と違うため、無効にする。
        // 出し方は、設定でアプリ内のSafariを全画面にしていれば全画面、そうでなければシートにする。
        case .openInAppSafari:
            Self.inAppBrowser(following: setting).browser(for: url).opensInApp ? Self.inAppBrowser(following: setting) : nil
        case .copyLink, .share: nil
        }
    }
}

/// タブバーと、タブの並びの設定画面に出す名前とアイコン。
extension TabItem: MenuItemPresentable {
    public func symbolName(favouriteIcon: FavouriteIcon) -> String {
        self == .favourites ? favouriteIcon.outline : symbolName
    }

    public var title: String {
        switch self {
        case .home: String(localized: "ホーム", bundle: .module)
        case .local: String(localized: "ローカル", bundle: .module)
        case .federated: String(localized: "連合", bundle: .module)
        case .notifications: String(localized: "通知", bundle: .module)
        case .search: String(localized: "検索", bundle: .module)
        case .bookmarks: String(localized: "ブックマーク", bundle: .module)
        case .favourites: String(localized: "お気に入り", bundle: .module)
        case .scheduled: String(localized: "予約投稿", bundle: .module)
        case .followedTags: String(localized: "フォロー中のハッシュタグ", bundle: .module)
        case .list(_, let title): title
        case .hashtag(let name, let title): title.isEmpty ? "#\(name)" : title
        case .accountHashtag(_, _, let name, let title): title.isEmpty ? "#\(name)" : title
        // ほかのサーバーの人のハンドルは長く、タブバーの幅に収まらないため、`@`より前だけを出す。
        case .profile(_, let acct, let title): title.isEmpty ? "@\(acct.prefix { $0 != "@" })" : title
        }
    }

    public var detail: String? {
        switch self {
        case .hashtag(let name, let title): title.isEmpty ? nil : "#\(name)"
        case .accountHashtag(_, let acct, let name, let title): title.isEmpty ? String(localized: "@\(acct)の投稿", bundle: .module, comment: "ハッシュタグは、名前を付けたら元のハッシュタグを添える。ユーザーのハッシュタグは、同じハッシュタグの項目と見分けられるよう、誰の投稿かを添える。プロフィールは、名前だけでは分からないハンドル（ほかのサーバーの人のサーバー、付けた名前のときはハンドル全体）を添える。") : String(localized: "#\(name)、@\(acct)の投稿", bundle: .module, comment: "ハッシュタグは、名前を付けたら元のハッシュタグを添える。ユーザーのハッシュタグは、同じハッシュタグの項目と見分けられるよう、誰の投稿かを添える。プロフィールは、名前だけでは分からないハンドル（ほかのサーバーの人のサーバー、付けた名前のときはハンドル全体）を添える。")
        case .profile(_, let acct, let title): title.isEmpty && !acct.contains("@") ? nil : "@\(acct)"
        default: nil
        }
    }

    public var symbolName: String {
        switch self {
        case .home: "house"
        case .local: "person.2"
        case .federated: "globe"
        case .notifications: "bell"
        case .search: "magnifyingglass"
        case .bookmarks: "bookmark"
        case .favourites: "star"
        case .scheduled: "clock"
        case .followedTags: "tag"
        case .list: "list.bullet"
        case .hashtag: "number"
        case .accountHashtag: "number.square"
        case .profile: "person.crop.circle"
        }
    }

    public static var mainSectionTitle: String { String(localized: "タブバー", bundle: .module) }
    public static var moreSectionTitle: String { String(localized: "切り替えタブ", bundle: .module) }
    public static var moreSectionNote: String? { String(localized: "タブバーの最後のタブにまとめて表示されます。", bundle: .module) }
    /// タブは1つずつ並ぶだけで、グループを分けるものがないため、区切り線を足させない。
    public static var supportsSeparators: Bool { false }
    public static var supportsRowSeparators: Bool { false }
    /// タブバーを空にできないため、最後の1つは無効にさせない。
    public static var requiresVisibleItem: Bool { true }
}

/// 投稿欄のボタンと＋のメニュー、並びの設定画面に出す、項目の名前とアイコン。
extension ComposeToolItem: MenuItemPresentable {
    public var title: String {
        switch self {
        case .visibility: String(localized: "公開範囲", bundle: .module)
        case .media: String(localized: "メディアを添付", bundle: .module)
        case .expand: String(localized: "広げて書く", bundle: .module)
        case .spoiler: String(localized: "注意書き", bundle: .module)
        case .poll: String(localized: "投票", bundle: .module)
        case .schedule: String(localized: "予約", bundle: .module)
        case .language: String(localized: "言語", bundle: .module)
        case .linkTitle: String(localized: "リンクにタイトルを付ける", bundle: .module)
        case .customEmoji: String(localized: "カスタム絵文字", bundle: .module)
        case .customize: String(localized: "カスタマイズ", bundle: .module)
        case .mention: String(localized: "メンション", bundle: .module)
        case .hashtag: String(localized: "ハッシュタグ", bundle: .module)
        case .discardDraft: String(localized: "下書きを破棄", bundle: .module)
        case .account: String(localized: "投稿するアカウント", bundle: .module)
        }
    }

    public var symbolName: String {
        switch self {
        case .visibility: "globe"
        case .media: "photo.on.rectangle"
        case .expand: "arrow.up.left.and.arrow.down.right"
        case .spoiler: "exclamationmark.triangle"
        case .poll: "chart.bar.doc.horizontal"
        case .schedule: "clock"
        case .language: "character.bubble"
        case .linkTitle: "link.badge.plus"
        case .customEmoji: "face.smiling"
        case .customize: "slider.horizontal.3"
        case .mention: "at"
        case .hashtag: "number"
        case .discardDraft: "trash"
        case .account: "person.crop.circle"
        }
    }

    public static var mainSectionTitle: String { String(localized: "＋のメニュー", bundle: .module) }
    public static var moreSectionTitle: String { String(localized: "ツールバー", bundle: .module) }
    public static var moreSectionNote: String? { String(localized: "入りきらない項目は＋のメニューに表示されます。", bundle: .module) }
    /// ツールバーは横並びの区切り線に関わらず横に並ぶ。
    public static var arrangesRowsInMoreSection: Bool { false }
}

extension ReactionMenuItem: MenuItemContentProviding {
    public var content: MenuItemContent {
        switch self {
        case .toggle: .own(title: String(localized: "リアクションする・外す", bundle: .module), symbolName: "face.smiling")
        case .reactedBy: .own(title: String(localized: "リアクションした人", bundle: .module), symbolName: "person.2")
        case .open: .own(title: String(localized: "開く", bundle: .module), symbolName: "arrow.up.left.and.arrow.down.right")
        case .customize: .own(title: String(localized: "カスタマイズ", bundle: .module), symbolName: "slider.horizontal.3")
        }
    }
}

extension CustomEmojiMenuItem: MenuItemContentProviding {
    public var content: MenuItemContent {
        switch self {
        case .copyShortcode: .own(title: String(localized: "ショートコードをコピー", bundle: .module), symbolName: "doc.on.doc")
        case .display: .own(title: String(localized: "表示", bundle: .module), symbolName: "eye")
        case .open: .own(title: String(localized: "開く", bundle: .module), symbolName: "arrow.up.left.and.arrow.down.right")
        case .share: .own(title: String(localized: "共有", bundle: .module), symbolName: "square.and.arrow.up")
        case .saveToPhotos: .own(title: String(localized: "写真に保存", bundle: .module), symbolName: "square.and.arrow.down")
        case .copyLink: .url(.copyLink)
        case .openInBrowser: .url(.openInBrowser)
        case .openInDefaultBrowser: .url(.openInDefaultBrowser)
        case .openInAppSafari: .url(.openInAppSafari)
        case .info: .own(title: String(localized: "メディアの情報", bundle: .module), symbolName: "info.circle")
        case .customize: .own(title: String(localized: "カスタマイズ", bundle: .module), symbolName: "slider.horizontal.3")
        }
    }
}

extension MediaMenuItem: MenuItemContentProviding {
    public var content: MenuItemContent {
        switch self {
        case .open: .own(title: String(localized: "開く", bundle: .module), symbolName: "arrow.up.left.and.arrow.down.right")
        case .share: .own(title: String(localized: "共有", bundle: .module), symbolName: "square.and.arrow.up")
        case .saveToPhotos: .own(title: String(localized: "写真に保存", bundle: .module), symbolName: "square.and.arrow.down")
        case .altText: .own(title: String(localized: "代替テキスト", bundle: .module), symbolName: "text.below.photo")
        case .translateText: .own(title: String(localized: "画像の文字を翻訳", bundle: .module), symbolName: "translate")
        case .copyLink: .url(.copyLink)
        case .openInBrowser: .url(.openInBrowser)
        case .openInDefaultBrowser: .url(.openInDefaultBrowser)
        case .openInAppSafari: .url(.openInAppSafari)
        case .status: .own(title: String(localized: "投稿", bundle: .module), symbolName: "text.bubble")
        case .info: .own(title: String(localized: "メディアの情報", bundle: .module), symbolName: "info.circle")
        case .customize: .own(title: String(localized: "カスタマイズ", bundle: .module), symbolName: "slider.horizontal.3")
        }
    }
}
