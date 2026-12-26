/// 投稿欄のツールバーまたは＋メニューに配置する項目。公開範囲や展開など投稿設定を変える項目と、添付や注意書きなど要素を追加する項目を含む。並び順の「その他」の境界を＋ボタンと見立て、境界より上は＋メニューに、下はツールバーの＋ボタン右側に常時表示する（設定の上からの並びが画面の左からの並びと一致するようにするため）。
/// 仕様はdocs/compose.mdの「＋のメニューとツールバー」を参照。
public enum ComposeToolItem: String, MenuItemKind {
    case visibility
    case media
    case expand
    case spoiler
    /// 本文の下に投票欄を表示する。表示中に選択すると解除する。
    case poll
    /// 返信や編集のラベルの下に予約日時の行を表示する。表示中に選択すると解除する。仕様はdocs/compose.mdの「予約投稿」を参照。
    case schedule
    /// 投稿言語を選ぶシートを表示する。仕様はdocs/compose.mdの「投稿の言語」を参照。
    case language
    /// 本文内のURLを選択し、リンク先ページのタイトルを挿入する。
    case linkTitle
    /// 絵文字ピッカーを表示する。表示中に選択するとキーボードへ戻す。
    case customEmoji
    /// この並び順を変更する画面を開く。他の項目と同様に配置場所を選べ、不要なら非表示にできる。
    case customize
    /// 本文のカーソル位置に半角の`@`を挿入し、補完候補を表示する（日本語キーボードでは半角`@`を入力しにくいため）。
    case mention
    /// 本文のカーソル位置に半角の`#`を挿入し、補完候補を表示する。
    case hashtag
    /// 下書きを破棄して投稿欄を空の状態に戻す。仕様はdocs/compose.mdの「＋のメニューとツールバー」を参照。
    case discardDraft
    /// 投稿するアカウントをログイン中アカウントから選択する。他アカウントでログインしていなければ表示しない。仕様はdocs/compose.mdの「ほかのアカウントで書く」を参照。
    case account

    /// ＋メニューはボタンの上方向に開き、下側ほど指が届きやすいため、使用頻度の低いカスタマイズを最上部に、入力中に繰り返し使う記号を最下部に配置する。
    /// カスタマイズのグループにはカスタマイズ項目のみを置く。
    public static let defaultLayout = MenuLayout<ComposeToolItem>(defaultElements: [
        .item(.customize, isVisible: true),
        .separator,
        .item(.linkTitle, isVisible: true),
        .rowSeparator(.medium),
        .item(.schedule, isVisible: true),
        .item(.poll, isVisible: true),
        .item(.spoiler, isVisible: true),
        .item(.language, isVisible: true),
        .item(.account, isVisible: false),
        .rowSeparator(.small),
        .item(.discardDraft, isVisible: false),
        .item(.mention, isVisible: true),
        .item(.hashtag, isVisible: true),
        .more,
        .item(.visibility, isVisible: true),
        .item(.media, isVisible: true),
        .item(.customEmoji, isVisible: true),
        .item(.expand, isVisible: true),
    ])
}

/// ツールバーと＋メニューへの項目の振り分け結果。
public struct ComposeToolPlacement: Equatable, Sendable {
    /// ツールバーの＋ボタン右側に並べる項目（表示順）。
    public var row: [ComposeToolItem]
    /// ＋メニューのグループ一覧（上から表示順）。ツールバーに収まりきらなかった項目は最後のグループに入る。空なら＋ボタンを表示しない。
    public var menu: [MenuLayout<ComposeToolItem>.Group]

    public var showsAddButton: Bool { !menu.isEmpty }

    public init(row: [ComposeToolItem], menu: [MenuLayout<ComposeToolItem>.Group]) {
        self.row = row
        self.menu = menu
    }

    /// ツールバーに常時表示する項目のうち、幅に収まりきらない分を末尾（右端）から＋メニューの最後のグループへ回す。
    /// ＋メニューはボタンの上に開くため、最後のグループが＋ボタンに最も近く、設定上で境界のすぐ下にあった順で並ぶ。
    /// ＋メニューが空で全項目がツールバーに収まる場合のみ＋ボタンを出さない。＋ボタンを出す場合はその幅も利用可能幅から差し引く。
    /// - Parameters:
    ///   - available: ツールバー上で追加項目と＋ボタンに使える幅。
    ///   - addButtonWidth: ＋ボタンの幅（隣接マージンを含む）。
    ///   - width: 各項目ボタンの幅（隣接マージンを含む）。
    public init(layout: MenuLayout<ComposeToolItem>, available: Double, addButtonWidth: Double, width: (ComposeToolItem) -> Double) {
        let groups = layout.groups
        // 境界より下（`more`）がツールバー、上（`main`）が＋メニュー。ツールバーでは区切り線を無視し、横並び区切り線も適用しない（ツールバーはもともと横並びのため）。
        let wanted = groups.more.flatMap(\.items)
        let menu = groups.main
        let widths = wanted.map(width)
        if menu.isEmpty, widths.reduce(0, +) <= available {
            self.init(row: wanted, menu: [])
            return
        }
        var remaining = available - addButtonWidth
        var count = 0
        for itemWidth in widths {
            guard itemWidth <= remaining else { break }
            remaining -= itemWidth
            count += 1
        }
        let overflow = Array(wanted.dropFirst(count))
        self.init(row: Array(wanted.prefix(count)), menu: menu + (overflow.isEmpty ? [] : [MenuLayout<ComposeToolItem>.Group(overflow)]))
    }
}
