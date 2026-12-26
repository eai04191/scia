import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 本文の外に置いた翻訳のアイコン。仕様は`docs/post-layout.md`の「表示」にある。
@Suite(.scratch, .failureState)
@MainActor
struct TranslationMarkTests {
    private struct FixedTranslator: StatusTranslating {
        func translate(_ parts: [TranslationPart], from source: String, to target: String, strategy: TranslationStrategy) async throws -> [TranslationPart] {
            parts.map { part in
                if case .text = part { .text("訳文") } else { part }
            }
        }
    }

    /// アイコンの置き場所。
    enum Place: CaseIterable {
        /// 本文の上に、単独で置く。
        case aboveBody
        /// 名前の文字の中に置く。
        case insideName

        var postLayout: PostLayout {
            let name = PostLayout.Child(.part(.name), length: .fit, inlineGap: .level(.s1), trailingInline: self == .insideName ? [.part(.translationMark)] : [])
            let mark: [PostLayout.Child] = self == .aboveBody ? [.part(.translationMark, length: .fit)] : []
            return PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [name, .part(.filterWarning, length: .fit)] + mark + [.part(.body, length: .fit), .part(.quote, length: .fit)])))
        }

        var quoteLayout: QuoteLayout {
            let name = QuoteLayout.Child(.part(.name), length: .fit, inlineGap: .level(.s1), trailingInline: self == .insideName ? [.part(.translationMark)] : [])
            let mark: [QuoteLayout.Child] = self == .aboveBody ? [.part(.translationMark, length: .fit)] : []
            return QuoteLayout(root: .stack(QuoteLayout.Stack(axis: .vertical, children: [name, .part(.filterWarning, length: .fit)] + mark + [.part(.body, length: .fit)])))
        }
    }

    /// 見えている翻訳のアイコンの数と、文字の中に空けたアイコンの場所の数。
    private struct Marks: Equatable {
        let icons: Int
        let gaps: Int

        static let none = Self(icons: 0, gaps: 0)

        @MainActor
        init(in view: UIView) {
            icons = view.descendants(of: TranslationMarkView.self).count { !$0.isHidden }
            gaps = view.descendants(of: EmojiLabel.self).count { !$0.isHidden && $0.attributedText?.hasTranslationMark == true }
        }

        init(icons: Int, gaps: Int) {
            self.icons = icons
            self.gaps = gaps
        }
    }

    private static let warning = FilterResult(filter: FilterResult.Filter(id: "1", title: "そば", context: [.home], filterAction: .warn))

    private func status(_ id: String, language: String, filtered: [FilterResult] = [], quote: Quote? = nil) -> Status {
        Status(
            id: id,
            createdAt: Date(timeIntervalSince1970: 0),
            account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil),
            content: "<p>Body.</p>",
            spoilerText: "",
            language: language,
            url: nil,
            quote: quote,
            filtered: filtered
        )
    }

    /// `status`を1件だけ並べ、訳文が届いたところまで進める。
    private func harness(showing status: Status, place: Place, scope: TaskScope) async throws -> TimelineHarness {
        let store = StatusTranslationStore(translator: FixedTranslator(), targetLanguage: "ja", strategy: .lowLatency, scope: scope, clock: TestClock(), applyInterval: { .zero })
        let harness = try TimelineHarness {
            $0.translations = store
            $0.filterWarnings = FilterWarnings(filtering: StatusFiltering(context: .home, myAccountID: nil))
        }
        harness.settings.postLayout = place.postLayout
        harness.settings.quoteLayout = place.quoteLayout
        harness.setStatuses([status])
        store.setLanguages(["en"])
        harness.viewController.applyTranslationLanguages()
        await scope.waitForRunning()
        #expect(store.translation(for: TranslationSource(status.displayed.quote?.quotedStatus ?? status)) != nil)
        harness.viewController.applyTranslations([.status(status.id)])
        harness.window.layoutIfNeeded()
        return harness
    }

    private func postView(in harness: TimelineHarness, of status: Status) throws -> PostContentView {
        try #require(harness.visibleCell(of: .status(status.id))?.contentView as? PostContentView)
    }

    /// 投稿のフィルターの警告を閉じている間は、本文と一緒にアイコンも隠し、名前の中に場所も空けない。
    @Test(arguments: Place.allCases)
    func collapsedFilterWarningHidesMark(place: Place) async throws {
        let scope = TaskScope()
        defer { scope.close() }
        let status = status("1", language: "en", filtered: [Self.warning])
        let harness = try await harness(showing: status, place: place, scope: scope)
        defer { harness.tearDown() }
        #expect(Marks(in: try postView(in: harness, of: status)) == .none)

        harness.viewController.toggleSpoiler(.filter, of: status, keeping: .status(status.id))
        harness.window.layoutIfNeeded()

        #expect(Marks(in: try postView(in: harness, of: status)) == Marks(icons: 1, gaps: place == .insideName ? 1 : 0))
    }

    /// 引用元のフィルターの警告を閉じている間は、引用のカードでも同じ。
    @Test(arguments: Place.allCases)
    func collapsedFilterWarningHidesMarkInQuote(place: Place) async throws {
        let scope = TaskScope()
        defer { scope.close() }
        let quoted = status("1", language: "en", filtered: [Self.warning])
        let status = status("2", language: "ja", quote: Quote(state: "accepted", quotedStatus: quoted))
        let harness = try await harness(showing: status, place: place, scope: scope)
        defer { harness.tearDown() }
        #expect(Marks(in: try #require(try postView(in: harness, of: status).embed)) == .none)

        harness.viewController.toggleSpoiler(.filter, of: quoted, keeping: .status(status.id))
        harness.window.layoutIfNeeded()

        #expect(Marks(in: try #require(try postView(in: harness, of: status).embed)) == Marks(icons: 1, gaps: place == .insideName ? 1 : 0))
    }
}
