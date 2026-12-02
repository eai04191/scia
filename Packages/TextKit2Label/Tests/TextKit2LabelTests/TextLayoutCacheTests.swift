import Testing
import UIKit
@testable import TextKit2Label

@MainActor
struct TextLayoutCacheTests {
    private func label(_ text: NSAttributedString, cache: TextLayoutCache?) -> TextKitLabel {
        let label = TextKitLabel()
        label.drawsWithTextKit = true
        label.numberOfLines = 1
        label.font = .systemFont(ofSize: 17)
        label.textColor = .black
        label.sharedLayoutCache = cache
        label.attributedText = text
        label.frame = CGRect(x: 0, y: 0, width: 180, height: 35)
        return label
    }

    private func layout(_ label: TextKitLabel) throws -> TextLayout {
        label.textLayout(of: try #require(label.attributedText))
    }

    private func image(_ label: TextKitLabel) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: label.bounds.size, format: format).image { _ in
            label.drawText(in: label.bounds)
        }.pngData()
    }

    @Test(arguments: ["共有した名前", "Arabic العربية", "名前👨‍👩‍👧と長いハンドル@example.social"])
    func sharesLayoutWithoutChangingDrawingOrHitTesting(string: String) throws {
        let cache = TextLayoutCache(totalCostLimit: 4096)
        let text = NSAttributedString(string: string)
        let first = label(text, cache: cache)
        let second = label(text, cache: cache)
        let reference = label(text, cache: nil)
        #expect(try layout(first).layoutManager === layout(second).layoutManager)
        let size = CGSize(width: 180, height: 1000)
        #expect(first.sizeThatFits(size) == reference.sizeThatFits(size))
        #expect(first.textKitBaselines(width: 180).first == reference.textKitBaselines(width: 180).first)
        let expected = try #require(image(reference))
        #expect(image(first) == expected)
        #expect(image(second) == expected)
        for x in stride(from: 0, to: 180, by: 8) {
            let point = CGPoint(x: x, y: 10)
            #expect(second.characterIndex(at: point) == reference.characterIndex(at: point))
        }
    }

    @Test func separatesTextWidthLineLimitAndFont() throws {
        let cache = TextLayoutCache(totalCostLimit: 8192)
        let first = label(NSAttributedString(string: "名前とハンドル"), cache: cache)
        let original = try layout(first)
        let second = label(NSAttributedString(string: "別の名前"), cache: cache)
        #expect(try layout(second).layoutManager !== original.layoutManager)
        second.attributedText = first.assignedText
        second.bounds.size.width = 90
        #expect(try layout(second).layoutManager !== original.layoutManager)
        second.bounds.size.width = 180
        second.numberOfLines = 0
        #expect(try layout(second).layoutManager !== original.layoutManager)
        second.numberOfLines = 1
        second.font = .systemFont(ofSize: 24)
        second.attributedText = NSAttributedString(string: "名前とハンドル")
        #expect(try layout(second).layoutManager !== original.layoutManager)
    }

    @Test func separatesColorAndTraits() throws {
        let cache = TextLayoutCache(totalCostLimit: 8192)
        let first = label(NSAttributedString(string: "名前", attributes: [.foregroundColor: UIColor.red]), cache: cache)
        let second = label(NSAttributedString(string: "名前", attributes: [.foregroundColor: UIColor.blue]), cache: cache)
        #expect(try layout(first).layoutManager !== layout(second).layoutManager)
        let text = try #require(first.attributedText)
        let light = try #require(cache.entry(for: text, width: 180, maximumLines: 1, style: first.textKitStyle, traits: UITraitCollection(userInterfaceStyle: .light)))
        let dark = try #require(cache.entry(for: text, width: 180, maximumLines: 1, style: first.textKitStyle, traits: UITraitCollection(userInterfaceStyle: .dark)))
        #expect(light.layout.layoutManager !== dark.layout.layoutManager)
    }

    @Test func sharesLayoutAcrossViewsWithEqualTraits() throws {
        let cache = TextLayoutCache(totalCostLimit: 8192)
        let root = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        let first = label(NSAttributedString(string: "同じ名前"), cache: cache)
        root.addSubview(first)
        let original = try layout(first)
        for _ in 0..<32 {
            let next = label(NSAttributedString(string: "同じ名前"), cache: cache)
            root.addSubview(next)
            #expect(next.traitCollection == first.traitCollection)
            #expect(try layout(next).layoutManager === original.layoutManager)
        }
    }

    @Test func mutableInputDoesNotChangeStoredKey() throws {
        let cache = TextLayoutCache(totalCostLimit: 8192)
        let first = label(NSAttributedString(string: "元"), cache: nil)
        let source = NSMutableAttributedString(string: "元", attributes: [.font: first.font as UIFont])
        let oldText = NSAttributedString(attributedString: source)
        let original = try #require(cache.entry(for: source, width: 180, maximumLines: 1, style: first.textKitStyle, traits: first.traitCollection))
        source.mutableString.setString("変更後")
        let again = try #require(cache.entry(for: oldText, width: 180, maximumLines: 1, style: first.textKitStyle, traits: first.traitCollection))
        #expect(again.layout.layoutManager === original.layout.layoutManager)
        #expect(again.layout.contentStorage.attributedString?.string == "元")
    }

    @Test func doesNotShareMutableAttachments() throws {
        let cache = TextLayoutCache(totalCostLimit: 4096)
        let attachment = NSTextAttachment()
        attachment.bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        let first = label(NSAttributedString(attachment: attachment), cache: cache)
        let second = label(NSAttributedString(attachment: attachment), cache: cache)
        #expect(try layout(first).layoutManager !== layout(second).layoutManager)
    }

    @Test func evictsOldLayoutWithoutInvalidatingItsLabel() throws {
        let cache = TextLayoutCache(totalCostLimit: 300)
        let first = label(NSAttributedString(string: "甲"), cache: cache)
        let original = try layout(first)
        let pixels = try #require(image(first))
        let other = label(NSAttributedString(string: "乙"), cache: cache)
        _ = try layout(other)
        let again = label(NSAttributedString(string: "甲"), cache: cache)
        #expect(try layout(again).layoutManager !== original.layoutManager)
        #expect(image(first) == pixels)
        #expect(image(again) == pixels)
    }
}
