import Foundation
import SciaTesting
import Testing
@testable import SciaCore

@Suite(.scratch)
@MainActor
struct AppearancePreviewSamplesTests {
    private func samples() -> AppearancePreviewSamples {
        let image = URL(string: "https://example.com/preview.png")!
        return AppearancePreviewSamples(
            now: Date(timeIntervalSince1970: 1_800_000_000),
            sources: PreviewSampleSources(
                avatar: image,
                animatedAvatar: image,
                darkCard: image,
                lightCard: image,
                photos: Dictionary(uniqueKeysWithValues: PreviewPhoto.allCases.map { ($0, image) }),
                linkCardURL: URL(string: "https://example.com/card")
            )
        )
    }

    private func statuses(_ elements: Set<AppearanceSampleElement>, focus: AppearanceFocus? = nil) -> [Status] {
        samples().statuses(isDark: false, elements: elements, focus: focus, appearance: AppearanceChoices())
    }

    /// 要素を1つ足しても、基本の投稿の書き手と、お気に入りとブーストの状態は変えない。要素は、その要素を見るのに要るものだけを足す。
    @Test(arguments: AppearanceSampleElement.allCases)
    func elementKeepsBaseAuthorAndReactions(element: AppearanceSampleElement) throws {
        let base = try #require(statuses([]).first).displayed
        let shown = try #require(statuses([element]).first).displayed
        #expect(shown.account.id == base.account.id)
        #expect(shown.favourited == (element == .reactionGlow))
        #expect(shown.reblogged == (element == .reactionGlow))
    }

    /// 基本の投稿は自分の投稿なので、フィルターの注記は基本の投稿に出す。自分の投稿には出ないフィルターの警告は、他ユーザーの投稿を1件足して出す。
    @Test func filterNoteOnBaseAndWarningOnOtherUsersPost() throws {
        let note = statuses([.filterNote])
        #expect(note.count == 1)
        let base = try #require(note.first)
        #expect(base.account.id == AppearancePreviewSamples.myAccountID)
        #expect(StatusFiltering(context: .home, myAccountID: AppearancePreviewSamples.myAccountID).verdict(for: base).ownMatchTitles.isEmpty == false)
        let warning = statuses([.filterWarning])
        #expect(warning.count == 2)
        let other = try #require(warning.last)
        #expect(other.account.id != AppearancePreviewSamples.myAccountID)
        #expect(StatusFiltering(context: .home, myAccountID: AppearancePreviewSamples.myAccountID).verdict(for: other).warningTitles.isEmpty == false)
    }

    /// 返信を示す投稿のコンテキストは、基本の投稿に付けても、ブーストと分けてもう1件にしても、同じ他ユーザーへの返信にする。選び方で見本のコンテキストが変わらないようにするため。
    @Test func replyLabelIsSameWhetherSplitOrNot() throws {
        let alone = try #require(statuses([.reply]).first).displayed
        let split = try #require(statuses([.boost, .reply]).last).displayed
        let me = AppearancePreviewSamples.myAccountID
        #expect(ReplyLabel(status: alone, myAccountID: me) == ReplyLabel(status: split, myAccountID: me))
        #expect(split.account.id == alone.account.id)
    }

    /// 公開範囲のアイコンの見本はフォロワーのみの投稿で見せ、ほかの公開範囲のスイッチを触っている間は、その公開範囲の投稿を足す。どのスイッチを変えても、見本のアイコンが変わるようにするため。
    @Test(arguments: VisibilitySymbolSwitch.allCases)
    func visibilitySwitchShowsItsVisibility(visibility: VisibilitySymbolSwitch) throws {
        let shown = statuses([.visibility], focus: .choice(.showsVisibilitySymbol(visibility))).map(\.displayed.visibility)
        #expect(shown.first == .private)
        #expect(shown.contains(visibility.visibility))
    }

    /// リンクカードを選んでいなければ、本文のリンクからもカードを作らない。
    @Test func longBodyAloneHasNoLinkCard() throws {
        let shown = try #require(statuses([.longBody]).first).displayed
        #expect(LinkCard(status: shown) == nil)
    }

    /// リンクカードと引用を両方選ぶと、引用のカードのある投稿にはカードを出さないので、引用を2件目に分ける。
    @Test func linkCardAndQuoteAreSplit() throws {
        let result = statuses([.linkCard, .quote])
        #expect(result.count == 2)
        let main = try #require(result.first).displayed
        #expect(LinkCard(status: main) != nil)
        #expect(main.quote == nil)
        #expect(result.last?.quote != nil)
    }

    /// 光の画面で「片方だけのときは全幅を光らせる」を触ると、切り替えで光の形が変わる投稿が見本にある。
    @Test func glowWidthChoiceChangesSomeSample() {
        let elements = AppearanceSampleElement.defaultSelection.union(AppearancePage.group("reactionGlow").sampleElements)
        let boost = SRGBColor(red: 0, green: 1, blue: 0)
        let favourite = SRGBColor(red: 1, green: 0.5, blue: 0)
        let changes = statuses(elements, focus: .choice(.reactionGlowFillsWidthWhenAlone)).contains { status in
            let shown = status.displayed
            func stops(_ fills: Bool) -> [ReactionGlowGradient.Stop] {
                ReactionGlowGradient(
                    boost: boost,
                    favourite: favourite,
                    boostLevel: shown.reblogged ? 1 : 0,
                    favouriteLevel: shown.favourited ? 1 : 0,
                    blendFraction: 0.2,
                    space: .oklab,
                    fillsWidthWhenAlone: fills
                ).stops()
            }
            return stops(false) != stops(true)
        }
        #expect(changes)
    }

    /// 要素を選び直しても、基本の投稿の表示する投稿のIDは変わらない。注意書きを開いた状態を、表示する投稿のIDで持つため。
    @Test func spoilerStaysOpenAcrossElements() throws {
        var expansion = SpoilerExpansion()
        for status in samples().spoilerStatuses {
            expansion.toggle(status)
        }
        for elements: Set<AppearanceSampleElement> in [[.spoiler], [.spoiler, .boost], [.spoiler, .boost, .reply, .media], [.spoiler, .filterNote]] {
            let status = try #require(statuses(elements).first)
            #expect(!expansion.isCollapsed(status))
        }
    }

    /// 次の投稿を並べると、ブーストや2件に分かれる要素と一緒でも、最後の2件が返信の線でつながる。
    @Test func nextPostsAreConnected() {
        for elements: Set<AppearanceSampleElement> in [[.nextPosts], [.nextPosts, .boost], Set(AppearanceSampleElement.allCases)] {
            let result = statuses(elements)
            let entries = result.map { TimelineEntry.status($0) }
            let connections = ReplyConnection.connections(in: entries)
            #expect(result.count == Set(result.map(\.id)).count)
            #expect(connections[entries[entries.count - 2].id]?.below == true)
            #expect(connections[entries[entries.count - 1].id]?.parentIsAbove == true)
        }
    }

    /// 選んだ要素は、プリセットによらず保存し、作り直した設定でも読める。既定はブーストだけ。
    @Test func selectionIsRemembered() {
        let defaults = TestScratch.defaults("AppearancePreviewSamplesTests-selection")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.appearanceSampleElements == [.boost])
        settings.appearanceSampleElements = [.media, .spoiler]
        #expect(AppSettings(defaults: defaults).appearanceSampleElements == [.media, .spoiler])
        settings.appearanceSampleElements = []
        #expect(AppSettings(defaults: defaults).appearanceSampleElements.isEmpty)
    }
}
