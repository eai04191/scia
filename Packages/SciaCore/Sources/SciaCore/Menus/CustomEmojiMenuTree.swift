/// カスタム絵文字のメニューの項目を選択したときの操作。
public enum CustomEmojiMenuCommand {
    /// `:shortcode:`の文字列をコピーする。
    case copyShortcode(String)
    /// 絵文字の表示方法を変更する。
    case setDisplay(CustomEmojiDisplay)
    case open
    case share
    case saveToPhotos
    case url(URLMenuCommand)
    /// メディア情報の行の値をコピーする。
    case copyValue(String)
    /// このメニューの項目配置を設定する画面を開く。
    case customize
}

/// カスタム絵文字のメニュー。投稿メニューやプロフィールの文章メニューの「カスタム絵文字」、および絵文字ピッカーでの長押し時に、設定で指定された並び順で組み立てる。
/// 決まりはdocs/menus.mdの「カスタム絵文字のメニュー」にある。
/// 各項目の実行処理は呼び出し側が持ち、ここでは呼び出し側が対応している項目のみを出す。
public struct CustomEmojiMenuTree {
    public let emoji: CustomEmoji
    /// 呼び出し側で各項目が実行可能か。falseの項目は出さない。
    public var open = false
    public var share = false
    public var saveToPhotos = false
    /// リンクを開くブラウザの設定。nilの場合、呼び出し側がURLを扱えないものとしてURLの項目を出さない。
    public var linkBrowser: LinkBrowser?
    /// 「開く」系項目を出すか。URLを開けないコンテキストではリンクのコピーのみを出す。
    public var opensURLs = true
    /// 現在の表示設定。nilの場合、表示設定を変更できないコンテキストとみなし「表示」を出さない。
    public var display: CustomEmojiDisplay?
    /// 元画像を読んで静止画であることが判明しているか。判明している場合は「表示」にアニメーション関連の選択肢を出さない。
    public var isKnownStill = false

    public init(emoji: CustomEmoji) {
        self.emoji = emoji
    }

    /// 出す項目がなければ空。
    @MainActor
    public func nodes(groups: MenuLayout<CustomEmojiMenuItem>.Groups) -> [MenuNode<CustomEmojiMenuCommand>] {
        groups.nodes { item in node(for: item).map { [$0] } ?? [] }
    }

    /// 絵文字ピッカーで、長押しした絵文字のプレビュー下に出すメニュー。
    /// タイトルは置かない。対象の絵文字はプレビュー表示と、「ショートコードをコピー」の項目に出す`:shortcode:`で判別できるため。
    @MainActor
    public func menu(groups: MenuLayout<CustomEmojiMenuItem>.Groups) -> MenuNode<CustomEmojiMenuCommand> {
        .submenu("", nodes(groups: groups))
    }

    /// ほかのメニューの「カスタム絵文字」に並べる、`:shortcode:`のサブメニュー。出す項目がなければnil。
    /// アイコンには絵文字の画像を置き、出せなければ「カスタム絵文字」のアイコンを置く。
    @MainActor
    public func submenu(groups: MenuLayout<CustomEmojiMenuItem>.Groups) -> MenuNode<CustomEmojiMenuCommand>? {
        let children = nodes(groups: groups)
        guard !children.isEmpty else { return nil }
        return .submenu(shortcodeText, icon: .customEmoji(emoji, fallbackSymbol: StatusMenuItem.customEmojis.symbolName), children)
    }

    /// 投稿に書ける形のショートコード。
    private var shortcodeText: String { ":\(emoji.shortcode):" }

    @MainActor
    private func node(for item: CustomEmojiMenuItem) -> MenuNode<CustomEmojiMenuCommand>? {
        if let action = item.urlAction {
            guard let linkBrowser, action == .copyLink || opensURLs else { return nil }
            return action.node(url: emoji.url, linkBrowser: linkBrowser).map(CustomEmojiMenuCommand.url)
        }
        switch item {
        case .copyShortcode:
            // メディア情報の行と同じく、コピー対象の文字列をタイトルにし、項目名をサブタイトルに置く。項目名をタイトルにすると、メニューの幅で2行に折り返すため。
            return .action(shortcodeText, subtitle: item.title, icon: .symbol(item.symbolName), .copyShortcode(shortcodeText))
        case .display:
            guard let display else { return nil }
            return .submenu(item.title, subtitle: display.title, icon: .symbol(item.symbolName), CustomEmojiDisplay.choices(isKnownStill: isKnownStill, current: display).map { choice in
                .action(choice.title, isSelected: choice == display, .setDisplay(choice))
            })
        case .open:
            return open ? action(item, .open) : nil
        case .share:
            return share ? action(item, .share) : nil
        case .saveToPhotos:
            return saveToPhotos ? action(item, .saveToPhotos) : nil
        case .info:
            return infoMenu(item)
        case .customize:
            return action(item, .customize)
        case .copyLink, .openInBrowser, .openInDefaultBrowser, .openInAppSafari:
            // URL関連の共通項目は上のif文で処理済み。
            return nil
        }
    }

    private func action(_ item: CustomEmojiMenuItem, _ command: CustomEmojiMenuCommand) -> MenuNode<CustomEmojiMenuCommand> {
        .action(item.title, icon: .symbol(item.symbolName), command)
    }

    /// メディアメニューの「メディアの情報」と同じく、値をタイトルにし、何の値かをサブタイトルに置く。選択すると値をコピーする。
    private func infoMenu(_ item: CustomEmojiMenuItem) -> MenuNode<CustomEmojiMenuCommand>? {
        let lines = MediaInfo(emoji.attachment, details: nil).lines
        guard !lines.isEmpty else { return nil }
        return .submenu(item.title, icon: .symbol(item.symbolName), lines.map { line in
            .action(line.value, subtitle: line.label, .copyValue(line.value))
        })
    }
}
