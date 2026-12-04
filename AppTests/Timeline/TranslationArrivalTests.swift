import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 自動翻訳の訳文が届いて本文を置き換えるときの見え方。
@Suite(.scratch, .failureState)
@MainActor
struct TranslationArrivalTests {
    private struct ExpandingTranslator: StatusTranslating {
        func translate(_ parts: [TranslationPart], from source: String, to target: String, strategy: TranslationStrategy) async throws -> [TranslationPart] {
            parts.map { part in
                if case .text(let text) = part { .text("訳文" + String(repeating: text, count: 8)) } else { part }
            }
        }
    }

    private func statuses(count: Int = 40) -> [Status] {
        let account = Account(id: "1", username: "a", acct: "a", displayName: "A", avatar: nil)
        return (0..<count).map { index in
            Status(
                id: String(9_000 - index),
                createdAt: Date(timeIntervalSince1970: 0),
                account: account,
                content: "<p>A post that is long enough to wrap onto the next line of the row.</p>",
                spoilerText: "",
                language: "en",
                url: nil
            )
        }
    }

    @Test func enablingTranslationRequestsVisibleRowsWithoutScrolling() async throws {
        let scope = TaskScope()
        defer { scope.close() }
        let store = StatusTranslationStore(translator: ExpandingTranslator(), targetLanguage: "ja", strategy: .lowLatency, scope: scope, clock: TestClock(), applyInterval: { .zero })
        let harness = try TimelineHarness { $0.translations = store }
        defer { harness.tearDown() }
        let all = statuses()
        harness.setStatuses(all)
        harness.viewController.prepareBodiesAroundVisibleRows()
        #expect(scope.runningCount == 0)
        let indices = harness.collectionView.indexPathsForVisibleItems.filter { $0.section == 0 }.map(\.item)
        try #require(!indices.isEmpty)
        store.setLanguages(["en"])
        harness.viewController.applyTranslationLanguages()
        await scope.waitForRunning()
        for index in indices {
            #expect(store.translation(for: TranslationSource(all[index])) != nil)
        }
    }

    @Test func fastScrollKeepsNearbyTranslationsPrepared() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let all = statuses(count: 200)
        harness.setStatuses(all)
        try harness.scroll(to: .status(all[100].id), at: .top)
        let visible = harness.collectionView.indexPathsForVisibleItems.map(\.item)
        let first = try #require(visible.min())
        let last = try #require(visible.max())
        let scope = TaskScope()
        defer { scope.close() }
        let store = StatusTranslationStore(translator: ExpandingTranslator(), targetLanguage: "ja", strategy: .lowLatency, scope: scope, clock: TestClock(), applyInterval: { .zero })
        store.setLanguages(["en"])
        harness.viewController.translations = store
        harness.viewController.preparedBodyRange = (first - 50)...(last - 50)
        harness.viewController.prepareBodiesAroundVisibleRows()
        harness.viewController.translations = nil
        await scope.waitForRunning()
        for index in (first - 12)...(last + 12) {
            #expect(store.translation(for: TranslationSource(all[index])) != nil, "近隣の投稿\(index)が翻訳されていません")
        }
    }

    /// 高さの変わる投稿の上端が見えていれば、その投稿の画面上の位置は変わらない。
    /// 上端が表示領域より上にあれば、伸びた分は上へ出し、その下の投稿の画面上の位置が変わらない。
    @Test(arguments: [CGFloat(0), 30])
    func translatedRowKeepsReadingPosition(offsetIntoRow: CGFloat) async throws {
        let scope = TaskScope()
        let store = StatusTranslationStore(translator: ExpandingTranslator(), targetLanguage: "ja", strategy: .lowLatency, scope: scope, clock: TestClock(), applyInterval: { .zero })
        store.setLanguages(["en"])
        let harness = try TimelineHarness { $0.translations = store }
        defer { harness.tearDown() }
        let all = statuses()
        harness.setStatuses(all)
        let target = all[20]
        try harness.scroll(to: .status(target.id), at: .top)
        harness.collectionView.contentOffset.y += offsetIntoRow
        harness.collectionView.layoutIfNeeded()
        let kept = offsetIntoRow > 0 ? all[21] : target
        let before = try #require(harness.windowMinY(of: .status(kept.id)))

        store.request([TranslationSource(target)])
        try await waitUntil { store.translation(for: TranslationSource(target)) != nil }
        harness.viewController.applyTranslations([.status(target.id)])

        let after = try #require(harness.windowMinY(of: .status(kept.id)))
        #expect(abs(after - before) <= 0.5)
        #expect(harness.secondaryText(of: target.id)?.hasPrefix("訳文") == true)
    }

    /// 上端が表示領域より上にある投稿が訳文で伸びるとき、本文より下の部品は、動き始めから画面上の同じ位置にあり、本文より上の部品は、前の画面上の位置から動く。
    /// 本文より下の部品は、行の中の座標では下へ押されるが、行が上へ伸びた分と差し引きで動かない。行の中の座標だけで動かすと、いったん上へ跳んでから下りて見える。
    @Test func partsKeepScreenPositionWhenRowGrowsUpward() async throws {
        let scope = TaskScope()
        let store = StatusTranslationStore(translator: ExpandingTranslator(), targetLanguage: "ja", strategy: .lowLatency, scope: scope, clock: TestClock(), applyInterval: { .zero })
        store.setLanguages(["en"])
        let harness = try TimelineHarness { $0.translations = store }
        defer { harness.tearDown() }
        harness.settings.postLayout = .standard
        let all = statuses()
        harness.setStatuses(all)
        let target = all[20]
        let id = TimelineViewController.ItemID.status(target.id)
        try harness.scroll(to: id, at: .top)
        harness.collectionView.contentOffset.y += 30
        harness.collectionView.layoutIfNeeded()
        let height = try #require(harness.visibleCell(of: id)?.bounds.height)

        store.request([TranslationSource(target)])
        try await waitUntil { store.translation(for: TranslationSource(target)) != nil }
        harness.viewController.applyTranslations([.status(target.id)])
        harness.collectionView.layoutIfNeeded()

        let cell = try #require(harness.visibleCell(of: id))
        #expect(cell.bounds.height > height, "訳文で行が伸びていません")
        let bar = try #require((cell.contentView as? PostContentView)?.postBody.actionBar, "アクションバーがありません")
        #expect(abs(harness.initialOffsetY(of: bar, in: cell)) < 0.5, "本文より下の部品が、動き始めに\(harness.initialOffsetY(of: bar, in: cell))ptずれています")
        // 本文より上の部品は、伸びた分だけ下の、前の画面上の位置から動く。
        // アバターは、はみ出しを扱うコンテナビューに入れておき、行の高さが変わるときのアニメーションはそのコンテナにかかる。
        let avatar = try #require(cell.contentView.subviews.first { !$0.isHidden && $0.subviews.contains { $0 is AvatarView } }, "アバターがありません")
        let grown = cell.bounds.height - height
        #expect(abs(harness.initialOffsetY(of: avatar, in: cell) - grown) < 0.5, "本文より上の部品が、前の位置から動いていません（\(harness.initialOffsetY(of: avatar, in: cell))pt、伸びは\(grown)pt）")
    }

    /// 本文の先頭に足す翻訳マークの余白は、先頭の文字のフォントと段落のスタイルだけを引き継ぐ。リンクを引き継ぐと、マークを選択して先頭のリンクが開いてしまう。
    @Test func translationMarkDoesNotInheritLink() throws {
        let url = try #require(URL(string: "https://example.com/a"))
        let font = UIFont.systemFont(ofSize: 15)
        let text = NSAttributedString(string: "example.com/a", attributes: [.font: font, .linkDestination: RichText.LinkDestination.url(url), .copiedLinkText: "https://example.com/a"])

        let reserved = RichTextRenderer.reservingTranslationMark(in: text)

        #expect(reserved.string.hasSuffix(" example.com/a"))
        #expect(reserved.length == text.length + 2)
        let attributes = reserved.attributes(at: 0, effectiveRange: nil)
        #expect(attributes[.linkDestination] == nil)
        #expect(attributes[.copiedLinkText] == nil)
        #expect(attributes[.font] as? UIFont == font)
        let attachment = try #require(attributes[.attachment] as? NSTextAttachment)
        #expect(attachment.bounds.height == EmojiFont.glyphHeight(of: font))
        #expect(reserved.attribute(.linkDestination, at: 2, effectiveRange: nil) != nil)
        // コピーと読み上げには、マークの余白を渡さない。
        #expect(reserved.copiedPlainText == "example.com/a")
        #expect(reserved.stringWithoutTranslationMark == "example.com/a")
    }

    /// 引用の段落から始まる本文では、マークの余白も引用の縦線の属性を持つ。縦線は行の先頭の文字の属性で決まる。
    @Test func translationMarkKeepsQuoteBars() {
        var renderer = RichTextRenderer(font: .systemFont(ofSize: 15), textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        let quote = RichText(blocks: [RichText.Block(inlines: [.text("引用", [])], quoteLevel: 1)])
        let plain = renderer.render(quote)
        renderer.marksTranslation = true

        let marked = renderer.render(quote)

        #expect(plain.attribute(.quoteBars, at: 0, effectiveRange: nil) != nil)
        #expect(marked.attribute(.quoteBars, at: 0, effectiveRange: nil) != nil)
    }

    /// 絵文字だけの本文には翻訳対象の語がないので、マークの余白を足さない。文字のない本文にも足さない。
    @Test func rendererDoesNotMarkBodyWithoutWords() {
        var renderer = RichTextRenderer(font: .systemFont(ofSize: 15), textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        renderer.marksTranslation = true

        #expect(!renderer.render(.plain("😀", emojis: [])).hasTranslationMark)
        #expect(!renderer.render(.plain("", emojis: [])).hasTranslationMark)
        #expect(renderer.render(.plain("word 😀", emojis: [])).hasTranslationMark)
    }

    /// テキストの選択では、マークの余白を選択範囲に含めない。
    @Test func selectionExcludesTranslationMark() {
        var renderer = RichTextRenderer(font: .systemFont(ofSize: 15), textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        renderer.marksTranslation = true
        let view = SelectableTextView(text: renderer.render(.plain("訳文の本文", emojis: [])))

        view.selectedRange = NSRange(location: 0, length: view.attributedText.length)
        view.textViewDidChangeSelection(view)

        #expect(view.selectedRange == NSRange(location: 2, length: 5))
    }

    private func line(_ y: CGFloat, width: CGFloat) -> TextReplacementTransition.Line {
        let rect = CGRect(x: 0, y: y, width: width, height: 20)
        return TextReplacementTransition.Line(rect: rect, words: [rect])
    }

    /// 段落の順に、先頭の行から組にする。時間は行の幅に応じて割り振り、続けてつなぐ。
    @Test func slotsRunInReadingOrderWithoutGaps() {
        let slots = TextReplacementTransition.slots(
            old: [[line(0, width: 100)], [line(30, width: 100)]],
            new: [[line(0, width: 100), line(20, width: 100)], [line(50, width: 200)]],
            duration: 1
        )

        #expect(slots.map(\.unit) == [0, 0, 1])
        #expect(slots[0].old != nil && slots[0].new != nil)
        #expect(slots[1].old == nil && slots[1].new != nil)
        #expect(slots[2].oldTargetY == 50)
        #expect(abs(slots[0].duration - 0.25) < 0.001)
        #expect(abs(slots[2].start - 0.5) < 0.001)
        #expect(abs((slots[2].start + slots[2].duration) - 1) < 0.001)
    }

    /// 段落の数が違えば、全体を1つの単位にして先頭から置き換える。
    @Test func mismatchedUnitsBecomeOneUnit() {
        let slots = TextReplacementTransition.slots(old: [[line(0, width: 100)]], new: [[line(0, width: 100)], [line(30, width: 100)]], duration: 1)

        #expect(Set(slots.map(\.unit)) == [0])
        #expect(slots.count == 2)
    }

    /// 新しい行のない前の行には、順番の時間を割り振らない。
    @Test func extraOldLinesTakeNoTurn() {
        let slots = TextReplacementTransition.slots(old: [[line(0, width: 100), line(20, width: 100)]], new: [[line(0, width: 100)]], duration: 1)

        #expect(slots[1].new == nil)
        #expect(slots[1].duration == 0)
        #expect(abs(slots[0].duration - 1) < 0.001)
    }

    /// 右から左に書く行では、右端の語から動き始める。
    @Test func rightToLeftLineStartsFromRight() {
        let right = CGRect(x: 80, y: 0, width: 20, height: 20)
        let left = CGRect(x: 0, y: 0, width: 20, height: 20)
        let rtl = TextReplacementTransition.Line(rect: CGRect(x: 0, y: 0, width: 100, height: 20), words: [right, left])
        let slot = TextReplacementTransition.Slot(unit: 0, old: rtl, new: nil, oldTargetY: 0, start: 0, duration: 1)

        #expect(TextReplacementTransition.wordStart(right, in: rtl, slot: slot) == 0)
        #expect(TextReplacementTransition.wordStart(left, in: rtl, slot: slot) > 0.5)
    }

    /// 不透明度を変える時間は、短い行でも一番長い行に合わせる。短い行だけ速く消えて前の行を追い越さないように。
    @Test func fadeDurationFollowsLongestLine() {
        let slots = TextReplacementTransition.slots(old: [[line(0, width: 300), line(20, width: 30)]], new: [[line(0, width: 300)]], duration: 1)

        #expect(abs(TextReplacementTransition.fadeDuration(slots: slots, fadeWidth: 0.5) - slots[0].duration * 0.5) < 0.001)
    }

    /// 同じ行の語は別のフレームに分ける。語に当たらない記号は前の語に含める。
    @Test func wordsSplitWithinLine() throws {
        let text = NSAttributedString(string: "ab, cd")
        var frames: [Int: CGRect] = [:]
        for index in 0..<6 {
            frames[index] = CGRect(x: CGFloat(index) * 10, y: 0, width: 10, height: 20)
        }

        let line = try #require(TextReplacementTransition.units(of: text, frames: frames).first?.first)

        #expect(line.words.count == 2)
        #expect(line.words[0].maxX == 40)
    }

    /// 改行で単位に分け、同じ行の文字は1つのフレームにまとめる。
    @Test func unitsGroupCharactersIntoLines() {
        let text = NSAttributedString(string: "ab\ncd")
        let frames: [Int: CGRect] = [
            0: CGRect(x: 0, y: 0, width: 10, height: 20),
            1: CGRect(x: 0, y: 20, width: 10, height: 20),
            3: CGRect(x: 0, y: 40, width: 10, height: 20),
        ]

        #expect(TextReplacementTransition.units(of: text, frames: frames).map(\.count) == [2, 1])
    }
}
