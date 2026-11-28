/// 見た目の設定のアイテムの画面に並べる、見た目の項目とレイアウトの項目のグループ。決まりはdocs/appearance.mdの「アイテムの画面」にある。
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

    /// 開いたときに開いておくグループ。
    public var initialPane: LayoutItemPane {
        switch self {
        case .overview: .appearance
        case .layoutTree: .layout
        }
    }
}

/// アイテムの画面に出すグループ。片方しかなければ、開閉もセグメンテッドコントロールも付けない。
public struct LayoutItemPanes: Equatable, Sendable {
    /// 出すグループ。見た目を上に、レイアウトを下に並べる。
    public let shown: [LayoutItemPane]

    public init(hasAppearance: Bool, hasLayout: Bool) {
        shown = (hasAppearance ? [LayoutItemPane.appearance] : []) + (hasLayout ? [.layout] : [])
    }

    /// 開閉するか選び分けるか。両方あるときだけ。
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

/// アイテムの画面で、見た目とレイアウトを分ける形。どちらにするかは作者が触って決める（docs/appearance.mdの「アイテムの画面」）。
public enum LayoutItemPaneStyle: String, TuningChoice {
    /// 見た目とレイアウトを上下に並べ、それぞれを開閉する。
    case disclosure
    /// セグメンテッドコントロールで、見た目とレイアウトのどちらかを出す。
    case segmented

    public var tuningTitle: String {
        switch self {
        case .disclosure: "開閉"
        case .segmented: "セグメンテッドコントロール"
        }
    }
}

/// 見た目の設定のトップの画面から開く、レイアウトの画面。決まりはdocs/post-layout.mdの「編集画面」にある。
public enum LayoutEditorScreen {
    /// URL（`settings/appearance/layout`など）に書く、レイアウトの画面の名前。
    public static let layoutURLName = "layout"

    /// URL（`settings/appearance/layout/text/<部品>`など）に書く、レイアウトの画面にプッシュする、文字のコンテナの自分の文字の項目の名前の前。
    private static let ownTextURLPrefix = "\(layoutURLName)/text/"

    /// 文字のコンテナにする部品`part`の、自分の文字の項目の名前。
    public static func ownTextURLName<Part: LayoutPart>(of part: Part) -> String {
        ownTextURLPrefix + part.rawValue
    }

    /// 名前が文字のコンテナにする部品の自分の文字の項目なら、その部品。
    public static func ownTextPart<Part: LayoutPart>(urlName: String) -> Part? {
        guard urlName.hasPrefix(ownTextURLPrefix), let part = Part(rawValue: String(urlName.dropFirst(ownTextURLPrefix.count))), Part.textParts.contains(part) else { return nil }
        return part
    }
}
