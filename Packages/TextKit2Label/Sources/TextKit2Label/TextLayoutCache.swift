import MemoryCache
public import UIKit

/// 複数のラベルで同じ文字配置を共有する。返された配置の文字ストレージとレイアウトマネージャーは変更しない。
@MainActor
public final class TextLayoutCache {
    private struct Key: Hashable {
        let text: NSAttributedString
        let style: TextKitLabelLayout.Style
        let width: CGFloat
        let lines: Int
        let traits: UITraitCollection

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.width == rhs.width && lhs.lines == rhs.lines && lhs.traits == rhs.traits
                && lhs.style == rhs.style && lhs.text.isEqual(to: rhs.text)
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(text.string)
            hasher.combine(width)
            hasher.combine(lines)
            hasher.combine(style.font)
            // ビューから得た等しいUITraitCollection同士でもhashが異なることがあるため、特性は等価比較だけに使う。
        }
    }

    struct Entry {
        let layout: TextLayout
        let metrics: TextKitLabelLayout.Metrics?
    }

    private var entries: CostLimitedCache<Key, Entry>

    /// 保持コストは配置1件を256、文字1つ（UTF-16）を2として数える。TextKitが内部に確保する実際のバイト数ではない。
    public init(totalCostLimit: Int) {
        entries = CostLimitedCache(totalCostLimit: totalCostLimit)
    }

    func entry(for text: NSAttributedString, width: CGFloat, maximumLines: Int, style: TextKitLabelLayout.Style, traits: UITraitCollection) -> Entry? {
        var hasAttachment = false
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            if value != nil { hasAttachment = true; stop.pointee = true }
        }
        // 添付の画像やboundsは、同じ文字列のまま外から書き換えられる。
        guard !hasAttachment else { return nil }
        let key = Key(text: text, style: style, width: width, lines: maximumLines, traits: traits)
        if let entry = entries.value(forKey: key) { return entry }
        let frozen = NSAttributedString(attributedString: text)
        let layout = TextKitLabelLayout.layout(of: frozen, width: width, maximumLines: maximumLines, style: style)
        let entry = Entry(layout: layout, metrics: TextKitLabelLayout.metrics(of: layout, displayScale: style.displayScale))
        let storedKey = Key(text: frozen, style: style, width: width, lines: maximumLines, traits: traits)
        entries.setValue(entry, forKey: storedKey, cost: 256 + frozen.length * 2)
        return entry
    }
}
