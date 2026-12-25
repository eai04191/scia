/// 割り当てた操作を、どこから選択したか。行えないときの扱いが、場所ごとに違う。
public enum ObjectActionSource: Sendable, CaseIterable {
    /// 対象のタップ。主な操作を行う既定のタップも含む。
    case tap
    /// 対象の長押し。MacとiPadの右クリックも、長押しとして扱う。
    case longPress
    /// 投稿をスワイプして出すボタン。
    case swipeButton
    /// 投稿の下のアクションバーのボタン。
    case actionBarButton
}

/// 「アクションバーを開く」で、投稿の下のアクションバーを開閉できるか。
public enum ActionBarOpening: Sendable, CaseIterable {
    /// アクションバーを出さない対象。投稿の行のほかは、どれもこれにする。
    case unsupported
    /// 投稿の行で、開いても見え方が変わらない。アクションバーをいつも出していて、「アクションバーを開いたとき」に出す子もない。
    case unchanged
    /// 投稿の行で、開閉すると見え方が変わる。
    case toggles
}

/// 選択された操作を、どう行うか。決まりはdocs/object-actions.mdの「項目を行う」にある。
/// 操作は、タップと長押しなら対象の設定（`ObjectActions`）から、ボタンなら選択されたボタンから取る。ハプティクスと、メニューを出す位置はUIで決める。
///
/// 長押しを受けるかも、これで決める。`objectMenu`なら、長押しを受けずにふだんのメニューを出す。受けてからメニューを出すと、長押しで行えることがない対象でハプティクスを返すため。
public enum ObjectActionResponse<Command> {
    /// 主な操作（投稿なら「スレッドを開く」）を行う。メニューの項目を組んで行うと、開く動きの起点などがタップと違うため、部品の今のタップの処理で行う。
    case primary
    /// 1つの操作を、メニューを出さずに行う。
    case perform(Command)
    /// サブメニューの中身を、その名前を見出しにしてメニューで出す。
    case submenu(MenuNode<Command>)
    /// いくつかの項目か、開いてから中身を読む項目を、メニューで出す。
    case menu([MenuNode<Command>])
    /// その対象のふだんのメニューを、設定の並びで出す。
    case objectMenu
    /// 投稿の下のアクションバーを開閉する。
    case toggleActionBar
    /// 行えないことを、このチップで伝える。
    case unavailable(Notice)
    /// 何もしない。
    case nothing

    /// - Parameters:
    ///   - primaryIsAvailable: 主な操作を今行えるか。スレッドの中心の投稿と、投稿のない通知の「スレッドを開く」は行えない。
    ///   - actionBar: アクションバーを開閉できるか。投稿の行では`AppSettings.actionBarOpening(isThreadFocus:)`で決める。
    ///   - singleItemMenu: その項目だけの並び（`MenuLayout.Groups.single`）で組んだ、対象のメニュー。出す項目がなければnil。主な操作のほかの項目を選択したときだけ呼ぶ。
    public init<Item: ObjectActionItem & MenuItemPresentable>(
        to action: ObjectAction<Item>,
        from source: ObjectActionSource,
        primaryIsAvailable: Bool = true,
        actionBar: ActionBarOpening = .unsupported,
        singleItemMenu: (Item) -> MenuNode<Command>?
    ) {
        switch action {
        case .menu:
            self = .objectMenu
        case .actionBar:
            self = switch actionBar {
            case .toggles: .toggleActionBar
            case .unchanged where source == .tap: .nothing
            case .unchanged, .unsupported: .unavailable(ObjectAction<Item>.openActionBarTitle, reason: nil, from: source)
            }
        case .item(let item) where item == Item.primaryItem:
            if primaryIsAvailable {
                self = .primary
            } else {
                // 既定のタップで選択するたびにチップを出さないよう、タップでは何も伝えない。
                self = source == .tap ? .nothing : .unavailable(item.title, reason: nil, from: source)
            }
        case .item(let item):
            self = switch MenuItemOutcome(singleItemMenu: singleItemMenu(item)) {
            case .perform(let command): .perform(command)
            case .submenu(let node): .submenu(node)
            case .menu(let nodes): .menu(nodes)
            case .unavailable(let reason): .unavailable(item.title, reason: reason, from: source)
            }
        }
    }

    /// 行えない項目。長押しでは、メニューの操作に届かなくなるので、ふだんのメニューを出す。
    private static func unavailable(_ title: String, reason: String?, from source: ObjectActionSource) -> Self {
        source == .longPress ? .objectMenu : .unavailable(.objectActionUnavailable(itemTitle: title, reason: reason))
    }
}

extension ObjectActions where Item: ObjectActionItem {
    /// 行のタップを受けるか。タップが主な操作で、今行えなければ、行を選択できないままにする。
    public func acceptsTap(primaryIsAvailable: Bool) -> Bool {
        primaryIsAvailable || !performsPrimary(.tap)
    }
}

extension AppSettings {
    /// 投稿の行を組むレイアウト。開いていない子を外す前のもの。
    /// スレッドで開いた投稿は、「スレッドで開いた投稿はすべて表示」がオンなら、選んだレイアウトによらず標準のレイアウトで組む（docs/post-layout.md）。
    public func postLayout(isThreadFocus: Bool) -> PostLayout {
        isThreadFocus && appearance.revealsAllPartsInThread ? .standard : postLayout
    }

    /// 投稿の行で、「アクションバーを開く」が開閉するか。行を組むレイアウトで決めるので、スレッドで開いた投稿では、ほかの投稿と違うことがある。
    /// スワイプのボタンを出すか、長押しを受けるか、開閉するかを、どれもこれで決める。
    public func actionBarOpening(isThreadFocus: Bool) -> ActionBarOpening {
        postLayout(isThreadFocus: isThreadFocus).opensActionBar ? .toggles : .unchanged
    }
}
