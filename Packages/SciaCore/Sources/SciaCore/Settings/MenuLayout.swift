/// メニューの項目の種類。対象（投稿、ユーザー）ごとに1つ作る。
/// `rawValue`は設定に保存するため、一度使った値は変えない。
public protocol MenuItemKind: RawRepresentable<String>, CaseIterable, Hashable, Sendable {
    /// 既定の並び順。項目を追加するときはここにも追加する（`BundledMenuDefaults`の場合はmenu-defaults.jsonに追加する）。追加項目を保存済みの並びのどこへ挿入するかも、この並び順で決まる。
    static var defaultLayout: MenuLayout<Self> { get }
    /// このメニューの並び順設定画面を開く項目。他に表示する項目がない場合は、この項目も表示しない。仕様はdocs/menus.mdの「並びの設定」を参照。
    static var customizeItem: Self? { get }
}

extension MenuItemKind {
    public static var customizeItem: Self? { nil }
}

/// 横並びグループの表示サイズ。`rawValue`は設定に保存するため、一度使用した値は変更しない。
public enum MenuRowSize: String, CaseIterable, Hashable, Sendable {
    /// アイコンと名前を縦に並べる。
    case medium
    /// アイコンだけを並べる。
    case small

    /// 1行に横に並ぶ項目数。この数を超えた項目は横並びの下に通常の行として続く（UIKitメニューがサイズごとに並べる上限数）。
    public var capacity: Int {
        switch self {
        case .medium: 3
        case .small: 4
        }
    }
}

/// メニューの並び順。項目、区切り線、「その他」の境界を1つの配列で表現する。仕様はdocs/menus.mdを参照。
public struct MenuLayout<Item: MenuItemKind>: Equatable, Sendable {
    public enum Element: Hashable, Sendable {
        /// 非表示にした項目も、同じ場所に残す。
        case item(Item, isVisible: Bool)
        case separator
        /// 区切り線と同様にグループを分け、これ以降のグループの項目をメニュー上で指定サイズで横並びに表示する。
        case rowSeparator(MenuRowSize)
        /// これ以降の項目は「その他」サブメニューに入る。配列内に1つだけ存在する。
        case more
        /// このバージョンで未知の項目や区切り。将来のバージョンで追加されたもので、位置を含め保存時の形式のまま保持する。メニューには表示しない（docs/settings-storage.md）。
        case unavailable(String)
    }

    /// 区切り線で分けたメニューの1つのグループ。
    public struct Group: Equatable, Sendable {
        public var items: [Item]
        /// 横並びの区切り線で始まるグループの場合、項目を横並びにするサイズ。
        public var row: MenuRowSize?

        public init(_ items: [Item], row: MenuRowSize? = nil) {
            self.items = items
            self.row = row
        }
    }

    /// メニューに表示する項目を区切り線でグループ分けしたもの。空のグループは含めない。
    public struct Groups: Equatable, Sendable {
        public var main: [Group]
        /// 「その他」サブメニューの内容。空なら「その他」を表示しない。
        public var more: [Group]

        /// 1グループのみの構成。アクションバーのボタン長押しメニューのように、固定項目だけを通常メニューと同じ仕組みで組み立てる際に使う。
        public static func items(_ items: [Item]) -> Groups {
            Groups(main: [Group(items)], more: [])
        }

        /// 1項目のみの構成。タップや長押しに割り当てた項目を通常メニューと同じ仕組みで組み立てる際に使う。
        public static func single(_ item: Item) -> Groups {
            Groups(main: [Group([item])], more: [])
        }

        /// `items`を除外した並び。項目が空になったグループは取り除く。表示文脈上不要な項目（ハッシュタグタイムラインでの「すべての投稿」など）を除外するために使う。
        /// 元のレイアウト（`MenuLayout`）から除くと不足項目として既定位置に再挿入されてしまうため、グループ化した後に除外する。
        /// 除外によって「その他」の外側が空になった場合は、「その他」の中身をそのまま展開する（「その他」項目1つだけのメニューになるのを防ぐため）。
        /// ユーザーが「その他」の外側をすべて非表示にしている設定では、除外前から外側が空なので、そのまま「その他」に残す。
        public func excluding(_ items: Set<Item>) -> Groups {
            func filtered(_ groups: [Group]) -> [Group] {
                groups.compactMap { group in
                    let kept = group.items.filter { !items.contains($0) }
                    return kept.isEmpty ? nil : Group(kept, row: group.row)
                }
            }
            let keptMain = filtered(main)
            let keptMore = filtered(more)
            if keptMain.isEmpty, !main.isEmpty {
                return Groups(main: keptMore, more: [])
            }
            return Groups(main: keptMain, more: keptMore)
        }
    }

    public private(set) var elements: [Element]

    /// 既定の並びを定義するためのイニシャライザ。各項目と「その他」がちょうど1つずつあるかは検証しない。
    /// 保存された値から生成する場合は`init(tokens:)`を使う。
    public init(defaultElements elements: [Element]) {
        self.elements = elements
    }

    /// 並べ替えや表示切り替え後の並び。不足している項目と「その他」は、保存された並びを読み込む際と同じルールで挿入する。
    public init(elements: [Element]) {
        self.elements = Self.completing(elements)
    }

    public var groups: Groups {
        groups(revealing: [])
    }

    /// `revealing`に含まれる項目は、非表示設定でも元の位置に表示する。
    private func groups(revealing: Set<Item>) -> Groups {
        var groups = Groups(main: [], more: [])
        var current: [Item] = []
        var row: MenuRowSize?
        var inMore = false
        func close(startingRow: MenuRowSize?) {
            if !current.isEmpty {
                let group = Group(current, row: row)
                if inMore { groups.more.append(group) } else { groups.main.append(group) }
            }
            current = []
            row = startingRow
        }
        for element in elements {
            switch element {
            case .item(let item, let isVisible):
                if isVisible || revealing.contains(item) { current.append(item) }
            case .separator:
                close(startingRow: nil)
            case .rowSeparator(let size):
                close(startingRow: size)
            case .more:
                close(startingRow: nil)
                inMore = true
            case .unavailable:
                break
            }
        }
        close(startingRow: nil)
        return groups
    }

    /// 他対象のメニュー内にこの対象のサブメニューとして表示するときの構成。タップや長押しに割り当てられた項目も、非表示にせず元の位置に表示する。
    /// 第1階層のメニューではタップや長押しで直接実行できるため隠せるが、サブメニュー内ではメニューを閉じて操作し直さずに済むよう表示する。仕様はdocs/menus.mdの「並びの設定」を参照。
    public func submenuGroups(actions: ObjectActions<Item>) -> Groups {
        groups(revealing: actions.assignedItems)
    }

    // MARK: - 保存

    /// 設定に保存するトークン表現。項目は`item:<rawValue>`または非表示の`hidden:<rawValue>`、区切り線は`separator`、横並び区切り線は`row`（アイコンのみの場合は`row:small`）、「その他」は`more`。
    public var tokens: [String] {
        elements.map { element in
            switch element {
            case .item(let item, let isVisible): "\(isVisible ? "item" : "hidden"):\(item.rawValue)"
            case .separator: "separator"
            case .rowSeparator(.medium): "row"
            case .rowSeparator(let size): "row:\(size.rawValue)"
            case .more: "more"
            case .unavailable(let token): token
            }
        }
    }

    /// 保存された並びを読み込む。未保存の項目は既定の位置に挿入する。
    /// このバージョンで未知のトークンは将来のバージョンで追加された項目や区切りのため、破棄せず位置ごと保持する（docs/settings-storage.md）。
    public init(tokens: [String]) {
        self.init(elements: tokens.map(Self.element(from:)))
    }

    static func element(from token: String) -> Element {
        switch token {
        case "separator": return .separator
        case "row": return .rowSeparator(.medium)
        case "more": return .more
        default:
            let parts = token.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return .unavailable(token) }
            if parts[0] == "row" {
                return MenuRowSize(rawValue: parts[1]).map(Element.rowSeparator) ?? .unavailable(token)
            }
            guard let item = Item(rawValue: parts[1]) else { return .unavailable(token) }
            switch parts[0] {
            case "item": return .item(item, isVisible: true)
            case "hidden": return .item(item, isVisible: false)
            default: return .unavailable(token)
            }
        }
    }

    // MARK: - 足りないものを差し込む

    /// 項目と「その他」の識別キー。挿入位置を決定する際、区切り線を位置カウントから除外するために使う。
    private enum Key: Hashable {
        case item(Item)
        case more
    }

    private static func key(of element: Element) -> Key? {
        switch element {
        case .item(let item, _): .item(item)
        case .more: .more
        case .separator, .rowSeparator, .unavailable: nil
        }
    }

    /// 重複した項目と「その他」は先に現れた方を残す。不足している項目と「その他」は、既定の並びで直前にある要素（区切り線を除く）の後ろに挿入し、表示状態は既定値に従う。
    /// 不足している項目には、既定の並びで隣接する区切り線も合わせて挿入する。仕様はdocs/menus.mdの「あとから項目が増えたとき」を参照。
    private static func completing(_ elements: [Element]) -> [Element] {
        var seen: Set<Key> = []
        var result = elements.filter { element in
            guard let key = key(of: element) else { return true }
            return seen.insert(key).inserted
        }
        let defaults = Item.defaultLayout.elements
        var previous: Key?
        for (offset, element) in defaults.enumerated() {
            guard let key = key(of: element) else { continue }
            defer { previous = key }
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            let index = previous.flatMap { anchor in result.firstIndex { Self.key(of: $0) == anchor } }.map { $0 + 1 } ?? 0
            guard case .item = element else {
                result.insert(element, at: index)
                continue
            }
            let before = offset > 0 ? defaults[offset - 1] : nil
            let after = offset + 1 < defaults.count ? defaults[offset + 1] : nil
            insert(element, at: index, separatorBefore: before.flatMap(separator(_:)), separatorAfter: after.flatMap(separator(_:)), into: &result)
        }
        return result
    }

    /// 項目を`index`に挿入し、既定の並びでその前後にあった区切り線も補う。配列の端や「その他」の境界に接する側、および既に区切り線がある側には追加しない。
    /// 前に区切り線が必要で、挿入位置の直後が既に区切り線である場合は、配列の先頭や「その他」境界であってもその区切り線の後ろへ挿入する（区切り線の連続を防ぎ、既定で横並び区切り線の下にあった項目を正しいグループに戻すため）。
    private static func insert(_ element: Element, at index: Int, separatorBefore: Element?, separatorAfter: Element?, into result: inout [Element]) {
        var index = index
        if separatorBefore != nil, index < result.count, separator(result[index]) != nil {
            index += 1
        } else if let separatorBefore, index > 0, result[index - 1] != .more {
            result.insert(separatorBefore, at: index)
            index += 1
        }
        result.insert(element, at: index)
        let next = index + 1
        if let separatorAfter, next < result.count, result[next] != .more, separator(result[next]) == nil {
            result.insert(separatorAfter, at: next)
        }
    }

    /// 区切り線（横並び区切り線を含む）であれば自身を、それ以外はnilを返す。
    private static func separator(_ element: Element) -> Element? {
        switch element {
        case .separator, .rowSeparator: element
        case .item, .more, .unavailable: nil
        }
    }
}

/// 投稿メニューの項目。通知メニューも対象投稿のこの項目群から組み立てる。
public enum StatusMenuItem: String, BundledMenuDefaults {
    /// 投稿のスレッドを開く。投稿と通知をタップしたときの既定動作。スレッドの中心となる投稿や、投稿を伴わない通知では表示しない。
    case openThread
    case reply
    case favourite
    case reblog
    case bookmark
    /// 投稿欄で対象投稿を引用して作成を開始する。引用対応サーバーでのみ表示され、引用不可の投稿では無効になる。
    case quote
    /// 絵文字ピッカーを開き、選択した絵文字でリアクションする。絵文字リアクション対応サーバーでのみ表示する（docs/emoji-reaction.md）。
    case emojiReaction
    /// 投稿の会話をミュートする。自分の投稿、通知、または自分へのメンションを含む投稿でのみ表示する。
    case muteConversation
    /// 自分の投稿をプロフィールに固定表示する。固定可能な自分の投稿でのみ表示する。
    case pin
    /// 公開範囲を選択してブーストするサブメニュー。未ブーストかつ公開またはひかえめな公開の投稿でのみ表示する。
    case reblogWithVisibility
    /// ログイン中の別アカウントとして投稿を操作するサブメニュー。複数アカウントでログインしている場合のみ表示する。仕様はdocs/other-accounts.mdを参照。
    case otherAccounts
    case copyLink
    /// 本文をプレーンテキストとしてコピーする。本文がある投稿でのみ表示する。
    case copyText
    /// 投稿行の本文を、その場でテキスト選択できる状態にする。本文が表示されている投稿でのみ表示する。
    case selectText
    case share
    /// タイムライン上で投稿の複数選択（順番付き）を開始する。選択した投稿は一括でブーストや共有ができる。仕様はdocs/batch-actions.mdを参照。
    case select
    /// リンクを開く場所の設定に従って開く。
    case openInBrowser
    /// 設定にかかわらず、既定のブラウザで開く。
    case openInDefaultBrowser
    /// 設定にかかわらず、アプリ内Safariで開く。
    case openInAppSafari
    /// 投稿の編集履歴を開く。編集済みの投稿でのみ表示する。
    case editHistory
    /// 投稿をお気に入りに登録したユーザー一覧を開く。お気に入りされた投稿でのみ表示する。
    case favouritedBy
    /// 投稿をブーストしたユーザー一覧を開く。ブーストされた投稿でのみ表示する。
    case rebloggedBy
    /// 投稿を引用した投稿一覧のタイムラインを開く。引用された投稿でのみ表示する。仕様はdocs/quote.mdの「引用した投稿のタイムライン」を参照。
    case quotedBy
    /// 自分の投稿を引用できる範囲を変更するサブメニュー。引用対応サーバー上の自分の投稿でのみ表示する。仕様はdocs/quote.mdの「投稿したあとに変える」を参照。
    case quotePolicy
    /// 自分の投稿への引用を取り消す。自分の投稿を引用しており引用が許可されている投稿でのみ表示する。仕様はdocs/quote.mdの「引用を取り消す」を参照。
    case revokeQuote
    /// 自分の投稿を投稿欄で編集する。自分の投稿でのみ表示する。
    case edit
    /// 自分の投稿を削除する。自分の投稿でのみ表示する。
    case delete
    /// 自分の投稿を投稿欄に戻し、送信時に元の投稿を削除して再投稿する。自分の投稿でのみ表示する。
    case redraft
    /// 通知を削除する。通知行でのみ表示する。
    case dismissNotification
    /// タイムライン上で添付ファイルをぼかす。添付ファイルがあり未ぼかし状態の投稿でのみ表示する。解除するときはぼかしをタップする。
    case hideMedia
    /// 本文をプレーンテキストとしてシステムの翻訳シートで翻訳する。本文がある投稿でのみ表示する。Mastodon APIによる翻訳とは別の機能。
    case systemTranslate
    /// 自動翻訳の原文と訳文を切り替える。訳文がある投稿でのみ表示する。
    case toggleTranslation
    /// 通知元のユーザーメニュー。通知でのみ表示する。
    case notifyingUser
    /// 投稿者のユーザーメニュー。ブーストの場合は元投稿の作者。
    case author
    /// ブーストしたユーザーのメニュー。ブースト投稿でのみ表示する。
    case booster
    /// メンションされたユーザーごとのメニュー。
    case mentionedUsers
    /// 投稿行に含まれるカスタム絵文字ごとの画像メニュー。カスタム絵文字を含む投稿でのみ表示する。
    case customEmojis
    /// 投稿内のハッシュタグごとのメニュー。ハッシュタグを含む投稿でのみ表示する。
    case hashtags
    /// 投稿をサーバーから再取得し、APIレスポンスのJSONを表示する。サーバーが付与した値（言語など）を確認するためのデバッグ用項目。
    case apiResponse

    /// このメニューの並び順設定画面を開く。仕様はdocs/menus.mdの「並びの設定」を参照。
    case customize
    public static var customizeItem: Self? { .customize }

    public static let defaultsKey = "status"
    public static let defaultLayout = MenuLayout<StatusMenuItem>.bundledDefault()
}

/// ユーザーのメニューの項目。投稿メニュー内でユーザーごとのサブメニューとして表示されるほか、本文のメンション長押し時とプロフィール画面でも表示する。
public enum UserMenuItem: String, BundledMenuDefaults {
    case profile
    /// 投稿欄のカーソル位置に`@acct`を挿入する。
    case mention
    /// サーバー名付きの`@username@domain`形式でコピーする。
    case copyHandle
    /// `@`を除いた`username`をコピーする。
    case copyUsername
    /// `domain`をコピーする。同じサーバーのユーザーの場合は、ログイン中サーバーのホスト名を使う。
    case copyServer
    /// プロフィールページのURLをコピーする。
    case copyLink
    /// プロフィールページのURLを共有する。
    case share
    /// プロフィールページを、リンクを開く場所の設定に従って開く。
    case openInBrowser
    /// 設定にかかわらず、既定のブラウザで開く。
    case openInDefaultBrowser
    /// 設定にかかわらず、アプリ内Safariで開く。
    case openInAppSafari
    /// 未フォローならフォローし、フォロー中なら解除、リクエスト中なら取り消す。以下の関係系項目は相手との関係に応じて表示し、自分自身には表示しない。
    case follow
    /// 対象ユーザーをどのリストに追加するかを選ぶシートを開く。Mastodonでは自分自身もリストに追加できるため、自分のプロフィールでも表示する。仕様はdocs/lists.mdの「リストに追加」を参照。
    case addToList
    /// フォローしている相手のブーストをホームタイムラインに表示するか切り替える。
    case showReblogs
    /// フォローしている相手が投稿したときに通知するか切り替える。
    case notify
    /// 対象ユーザーの投稿を自動翻訳するか切り替える。自動翻訳がオンのときのみ表示する。仕様はdocs/auto-translation.mdの「対象」を参照。
    case autoTranslation
    case editDisplay
    /// フォローしている相手を自分のプロフィールで紹介する。紹介済みなら解除する。
    case endorse
    /// 相手プロフィールに自分専用のメモを書くシートを開く。既存メモがあれば編集する。メモはRelationship APIの応答に含まれる。
    case note
    /// 未ミュートなら期間を選んでミュートし、ミュート中なら解除する。
    case mute
    /// 未ブロックならブロックし、ブロック中なら解除する。
    case block
    /// 他サーバーのユーザーのドメインが未ブロックならブロックし、ブロック中なら解除する。同じサーバーのユーザーには表示しない。
    case blockDomain
    /// 通報シートを開く。
    case report
    /// ログイン中の別アカウントとして対象ユーザーを操作するサブメニュー。複数アカウントでログインしている場合のみ表示する。仕様はdocs/other-accounts.mdを参照。
    case otherAccounts

    /// このメニューの並び順設定画面を開く。仕様はdocs/menus.mdの「並びの設定」を参照。
    case customize
    public static var customizeItem: Self? { .customize }

    public static let defaultsKey = "user"
    public static let defaultLayout = MenuLayout<UserMenuItem>.bundledDefault()

    /// コピー系項目。プロフィールのハンドルを選択したときのメニューもこの順で並べる。
    public static let copyItems: [UserMenuItem] = [.copyHandle, .copyUsername, .copyServer, .copyLink]

    /// コピー系項目のうち、ハンドルの一部をコピーするもの。その他はnil。
    public var handlePart: UserHandlePart? {
        switch self {
        case .copyHandle: .handle
        case .copyUsername: .username
        case .copyServer: .server
        default: nil
        }
    }

    /// 相手との関係によって内容が変わる項目。通報は関係に依存せず、自分に表示しないかはIDで決まるため含めない。
    public var dependsOnRelationship: Bool {
        switch self {
        case .follow, .showReblogs, .notify, .endorse, .note, .mute, .block, .blockDomain: true
        // 「別のアカウントで」内の関係は、そのアカウントで再読み込みする（`UserMenuTree.refreshOtherAccounts(of:groups:)`）。
        case .profile, .mention, .copyHandle, .copyUsername, .copyServer, .copyLink, .share, .openInBrowser, .openInDefaultBrowser, .openInAppSafari, .addToList, .autoTranslation, .editDisplay, .report, .otherAccounts, .customize: false
        }
    }
}

extension MenuLayout<UserMenuItem>.Groups {
    /// 表示中の項目に、相手との関係によって内容が変わるものが含まれるか。含まれなければメニューを開いても関係を取得しない。
    public var needsRelationship: Bool {
        (main + more).flatMap(\.items).contains(where: \.dependsOnRelationship)
    }
}

/// 本文のURLリンクを長押ししたときのメニュー項目。
public enum LinkMenuItem: String, BundledMenuDefaults {
    /// タップ時と同様に、リンクを開く場所の設定に従って開く。
    case openInBrowser
    /// 設定にかかわらず、既定のブラウザで開く。
    case openInDefaultBrowser
    /// 設定にかかわらず、アプリ内Safariで開く。http・https以外のリンクでは無効になる。
    case openInAppSafari
    /// リンク先をプロフィールとして検索し、見つかればプロフィール画面を開く。
    /// `@`が付かないプロフィールURL（Pixelfedなど）もあり、URL形式や本文HTML、リンクカードからはプロフィールか判別できないため、ユーザー操作で明示的に実行する。
    /// 検索にはサーバー側で相手ページの取得処理が走るため、選択されたときのみ実行する。
    case openAsProfile
    case copyLink
    case share

    /// このメニューの並び順設定画面を開く。仕様はdocs/menus.mdの「並びの設定」を参照。
    case customize
    public static var customizeItem: Self? { .customize }

    public static let defaultsKey = "link"
    public static let defaultLayout = MenuLayout<LinkMenuItem>.bundledDefault()
}

/// 外部サービスの投稿（Xの投稿カードなど）を長押ししたときのメニュー項目。仕様はdocs/menus.mdの「メニューの単位」を参照。
public enum ExternalPostMenuItem: String, BundledMenuDefaults {
    /// 元の投稿を、リンクを開く場所の設定に従って開く。
    case openInBrowser
    /// 設定にかかわらず、既定のブラウザで開く。
    case openInDefaultBrowser
    /// 設定にかかわらず、アプリ内Safariで開く。
    case openInAppSafari
    case copyLink
    /// 本文をプレーンテキストとしてコピーする。本文がある投稿でのみ表示する。
    case copyText
    case share
    /// 本文をプレーンテキストとしてシステムの翻訳シートで翻訳する。本文がある投稿でのみ表示する。
    case systemTranslate
    /// 自動翻訳の訳文と原文を切り替える。訳文がある投稿でのみ表示する。
    case toggleTranslation

    /// このメニューの並び順設定画面を開く。仕様はdocs/menus.mdの「並びの設定」を参照。
    case customize
    public static var customizeItem: Self? { .customize }

    public static let defaultsKey = "externalPost"
    public static let defaultLayout = MenuLayout<ExternalPostMenuItem>.bundledDefault()
}

/// プロフィールの表示名・自己紹介・補足情報の行を長押ししたときのメニュー項目。仕様はdocs/menus.mdの「プロフィールの文章のメニュー」を参照。
public enum ProfileTextMenuItem: String, BundledMenuDefaults {
    /// 文章をプレーンテキストとしてコピーする。テキストがある文章でのみ表示する。
    case copyText
    /// 補足情報のラベルをプレーンテキストとしてコピーする。テキストを含むラベルがある補足情報行でのみ表示する。
    case copyLabel
    /// 文章をプレーンテキストとしてシステムの翻訳シートで翻訳する。テキストがある文章でのみ表示する。
    case systemTranslate
    /// 文章に含まれるカスタム絵文字ごとの画像メニューを表示する。絵文字を含む文章でのみ表示する。
    case customEmojis

    /// このメニューの並び順設定画面を開く。仕様はdocs/menus.mdの「並びの設定」を参照。
    case customize
    public static var customizeItem: Self? { .customize }

    public static let defaultsKey = "profileText"
    public static let defaultLayout = MenuLayout<ProfileTextMenuItem>.bundledDefault()
}

/// 本文のハッシュタグを長押ししたときのメニュー項目。
public enum HashtagMenuItem: String, BundledMenuDefaults {
    /// ハッシュタグのタイムラインを開く。ハッシュタグをタップしたときと同じ動作。
    case timeline
    /// 投稿の本文なら投稿者、プロフィールなら対象ユーザーの、このハッシュタグが付いた投稿を開く。
    case accountStatuses
    /// 投稿欄のカーソル位置に`#名前`を挿入する。
    case addToCompose
    /// フォローする。フォロー済みなら解除する。
    case follow
    /// このハッシュタグが付いた投稿をサーバーのフィルターで隠す。ミュート中なら解除する。
    case mute
    /// リンクを開く場所の設定に従って開く。
    case openInBrowser
    /// 設定にかかわらず、既定のブラウザで開く。
    case openInDefaultBrowser
    /// 設定にかかわらず、アプリ内Safariで開く。
    case openInAppSafari
    case copyLink
    case share
    /// 自分のプロフィールの注目のハッシュタグに掲載する。掲載済みなら外す。
    case feature

    /// このメニューの並び順設定画面を開く。仕様はdocs/menus.mdの「並びの設定」を参照。
    case customize
    public static var customizeItem: Self? { .customize }

    public static let defaultsKey = "hashtag"
    public static let defaultLayout = MenuLayout<HashtagMenuItem>.bundledDefault()
}

/// 投稿の絵文字リアクションボタンを長押ししたときのメニュー項目。仕様はdocs/emoji-reaction.mdの「リアクションのボタンのメニュー」を参照。
public enum ReactionMenuItem: String, BundledMenuDefaults {
    /// その絵文字のリアクションを付け外しする。ボタンをタップしたときと同じ動作。
    case toggle
    /// その絵文字でリアクションしたユーザー一覧を開く。
    case reactedBy
    /// カスタム絵文字の画像をビューアで開く。画像があるカスタム絵文字でのみ表示する。
    case open

    /// このメニューの並び順設定画面を開く。仕様はdocs/menus.mdの「並びの設定」を参照。
    case customize
    public static var customizeItem: Self? { .customize }

    public static let defaultsKey = "reaction"
    public static let defaultLayout = MenuLayout<ReactionMenuItem>.bundledDefault()
}

/// カスタム絵文字のメニュー項目。投稿メニュー・プロフィール文章メニューの「カスタム絵文字」や、絵文字パレットの長押しで表示する。仕様はdocs/menus.mdの「カスタム絵文字のメニュー」を参照。
public enum CustomEmojiMenuItem: String, BundledMenuDefaults {
    /// `:shortcode:`の文字列をコピーする。
    case copyShortcode
    /// この絵文字の表示方法（表示する、遅く再生、アニメーションしない、ショートコードで表示、表示しない）を選択するサブメニュー。
    case display
    /// 絵文字の画像をビューアで開く。
    case open
    /// 絵文字の画像ファイルを共有する。
    case share
    /// 絵文字の画像を写真ライブラリに保存する。
    case saveToPhotos
    /// 絵文字の画像URLをコピーする。
    case copyLink
    /// リンクを開く場所の設定に従って絵文字の画像URLを開く。
    case openInBrowser
    /// 設定にかかわらず、既定のブラウザで開く。
    case openInDefaultBrowser
    /// 設定にかかわらず、アプリ内Safariで開く。
    case openInAppSafari
    /// 画像の解像度や形式などを表示するサブメニュー。
    case info

    /// このメニューの並び順設定画面を開く。仕様はdocs/menus.mdの「並びの設定」を参照。
    case customize
    public static var customizeItem: Self? { .customize }

    public static let defaultsKey = "customEmoji"
    public static let defaultLayout = MenuLayout<CustomEmojiMenuItem>.bundledDefault()
}

/// タイムラインのサムネイル、リンクカード画像、プロフィール画像を長押ししたとき、およびビューアのメニュー項目。仕様はdocs/menus.mdの「メディアのメニュー」を参照。
public enum MediaMenuItem: String, BundledMenuDefaults {
    /// ビューアで開く。ビューア内では表示しない。
    case open
    /// ファイルを共有する。
    case share
    /// 写真ライブラリに保存する。保存可能な画像・動画・GIFでのみ表示する。
    case saveToPhotos
    /// 代替テキストの全文を表示する。代替テキストが設定されているときのみ表示する。
    case altText
    /// 画像から認識したテキストをシステムの翻訳シートで翻訳する。ビューアでテキストを認識できたときのみ表示する。
    case translateText
    /// ファイルのURLをコピーする。
    case copyLink
    /// リンクを開く場所の設定に従ってファイルのURLを開く。
    case openInBrowser
    /// 設定にかかわらず、既定のブラウザで開く。
    case openInDefaultBrowser
    /// 設定にかかわらず、アプリ内Safariで開く。
    case openInAppSafari
    /// メディア元投稿のメニュー。ビューアとプロフィール画像では表示しない。
    case status
    /// 解像度や形式などを表示するサブメニュー。
    case info

    /// このメニューの並び順設定画面を開く。仕様はdocs/menus.mdの「並びの設定」を参照。
    case customize
    public static var customizeItem: Self? { .customize }

    public static let defaultsKey = "media"
    public static let defaultLayout = MenuLayout<MediaMenuItem>.bundledDefault()
}

/// 並び順設定画面で、ドラッグの代わりにボタンやメニューで行を移動する方向。MacのDesigned for iPad環境で使う（docs/menus.md）。
public enum MenuLayoutMove: Sendable, CaseIterable {
    case up
    case down
    case toTop
    case toBottom

    public var title: String {
        switch self {
        case .up: SettingsTexts.MenuLayout.moveUp
        case .down: SettingsTexts.MenuLayout.moveDown
        case .toTop: SettingsTexts.MenuLayout.moveToTop
        case .toBottom: SettingsTexts.MenuLayout.moveToBottom
        }
    }

    /// 長さ`count`の配列で、`index`の行を移動させた後の挿入先インデックス。移動しない場合はnil。
    /// 「その他」の境界も1要素として扱うため、上下に1つ移動して境界と入れ替わると、行は境界の反対側セクションへ移る。
    public func destination(from index: Int, count: Int) -> Int? {
        guard (0..<count).contains(index) else { return nil }
        let destination = switch self {
        case .up: index - 1
        case .down: index + 1
        case .toTop: 0
        case .toBottom: count - 1
        }
        return destination != index && (0..<count).contains(destination) ? destination : nil
    }
}
