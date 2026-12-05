import Foundation

/// 外観設定のアイテム画面に並べる、外観項目とレイアウト項目のグループ。決まりはdocs/appearance.mdの「アイテムの画面」にある。
public enum LayoutItemPane: Hashable, Sendable, CaseIterable {
    case appearance
    case layout

    public var title: String {
        switch self {
        case .appearance: PostLayoutEditorTexts.appearanceItems
        case .layout: PostLayoutEditorTexts.layoutItems
        }
    }
}

/// アイテムの画面を開いた場所。開いたときに、どちらのグループを開くかを決める。
public enum LayoutItemOrigin: Hashable, Sendable {
    /// トップの画面か、URL。
    case overview
    /// レイアウトの画面。
    case layoutTree

    /// 画面を開いたときに初期表示するグループ。
    public var initialPane: LayoutItemPane {
        switch self {
        case .overview: .appearance
        case .layoutTree: .layout
        }
    }
}

/// アイテムの画面に出すグループ。片方しかなければ、開閉もセグメンテッドコントロールも付けない。
public struct LayoutItemPanes: Equatable, Sendable {
    /// 出すグループ。外観を上に、レイアウトを下に並べる。
    public let shown: [LayoutItemPane]

    public init(hasAppearance: Bool, hasLayout: Bool) {
        shown = (hasAppearance ? [LayoutItemPane.appearance] : []) + (hasLayout ? [.layout] : [])
    }

    /// 開閉または切り替えが可能か。両方あるときだけtrue。
    public var isSwitchable: Bool { shown.count > 1 }

    /// プレビューをどちらのグループに合わせて出すか。開閉ではレイアウトを開いているときだけレイアウトプレビューにし、セグメンテッドコントロールでは選んでいるほうにする。片方しかなければ、その片方。
    public func previewPane(style: LayoutItemPaneStyle, expanded: Set<LayoutItemPane>, selected: LayoutItemPane) -> LayoutItemPane {
        guard isSwitchable else { return shown.first ?? .appearance }
        switch style {
        case .disclosure: return expanded.contains(.layout) ? .layout : .appearance
        case .segmented: return selected
        }
    }
}

/// アイテムの画面で、外観とレイアウトを分ける形。どちらにするかは作者が触って決める（docs/appearance.mdの「アイテムの画面」）。
public enum LayoutItemPaneStyle: String, TuningChoice {
    /// 外観とレイアウトを上下に並べ、それぞれを開閉する。
    case disclosure
    /// セグメンテッドコントロールで、外観とレイアウトのどちらかを出す。
    case segmented

    public var tuningTitle: String {
        switch self {
        case .disclosure: String(localized: "開閉", bundle: .module)
        case .segmented: String(localized: "セグメンテッドコントロール", bundle: .module)
        }
    }
}

/// 外観設定のトップ画面から開くレイアウト画面。決まりはdocs/post-layout.mdの「編集画面」にある。
public enum LayoutEditorScreen {
    /// URL（`settings/appearance/layout`など）に書く、レイアウト画面の名前。
    public static let layoutURLName = "layout"

    /// レイアウト画面からプッシュ遷移する、テキストコンテナ自身のテキスト項目に使うURL（`settings/appearance/layout/text/<部品>`など）のプレフィックス。
    private static let ownTextURLPrefix = "\(layoutURLName)/text/"

    /// テキストコンテナとする部品`part`自身のテキスト項目のURL名。
    public static func ownTextURLName<Part: LayoutPart>(of part: Part) -> String {
        ownTextURLPrefix + part.rawValue
    }

    /// URL名がテキストコンテナとする部品自身のテキスト項目であれば、その部品を返す。
    public static func ownTextPart<Part: LayoutPart>(urlName: String) -> Part? {
        guard urlName.hasPrefix(ownTextURLPrefix), let part = Part(rawValue: String(urlName.dropFirst(ownTextURLPrefix.count))), Part.textParts.contains(part) else { return nil }
        return part
    }
}
