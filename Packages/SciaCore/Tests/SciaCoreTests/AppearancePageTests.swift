import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// 「外観」の「投稿」の画面の単位。決まりはdocs/appearance.mdの「項目の並び」にある。
@MainActor
struct AppearancePageTests {
    /// どの数値の項目も、「外観」の「投稿」と「外観」の「引用」を合わせて、ちょうど1つの画面に並ぶ。いくつもの部品に効く項目を作ると、部品ごとに変えられなくなるため。
    @Test func everyValueBelongsToExactlyOnePage() {
        for value in AppearanceCatalog.values {
            let pages = AppearancePage.owners.filter { $0.values.contains(value) }
            #expect(pages.count == 1, "\(value.id): \(pages)")
        }
    }

    /// 「外観」の「通知」のテキストの選択肢は、通知の画面に並ぶ（`AppearanceTextTests`）。
    @Test func everyChoiceBelongsToExactlyOnePage() {
        let notificationChoices = Set(AppearanceTexts.notification.flatMap(\.emojiChoices))
        for choice in AppearanceChoice.allCases where !notificationChoices.contains(choice) {
            let pages = AppearancePage.owners.filter { $0.choices.contains(choice) }
            #expect(pages.count == 1, "\(choice): \(pages)")
        }
    }

    /// 投稿の部品の外にも効く選択肢は、部品の画面に置かず、分類「アプリ全体」に置く。
    @Test func appWideChoicesAreNotOnPartPages() {
        let appWide = AppearancePage.global.choices
        #expect(Set(appWide) == [.glyphLanguage, .emojiStyle, .animatesCustomEmojis, .animatesAvatars, .showsAvatarBorder, .favouriteSymbol])
    }

    /// 「全体」の画面では、アバターの3項目を、読んだ順に1つのセクションにまとめ、ほかの選択肢のセクションにも数値の項目のセクションにも重ねて並べない。
    @Test func globalPageGroupsAvatarItems() {
        let page = AppearancePage.global
        #expect(page.sections.map(\.items) == [[.value(AppearanceCatalog.avatarCornerRatio), .choice(.showsAvatarBorder), .choice(.animatesAvatars)]])
        #expect(page.otherChoices == [.glyphLanguage, .emojiStyle, .animatesCustomEmojis, .favouriteSymbol])
        #expect(page.mainValues.isEmpty && page.detailValues.isEmpty)
    }

    /// 公開範囲のアイコンを出すかのスイッチは、選べる4つの公開範囲の名前で「公開範囲のアイコン」の部品の画面に並び、既定は公開だけを隠す。サーバー独自の公開範囲は選べず、いつも出す。
    @Test func visibilitySymbolSwitchesPerVisibility() {
        let choices = AppearancePage.part(.visibility).choices
        #expect(choices == AppearanceChoice.visibilitySymbolChoices)
        #expect(choices.map(\.title) == VisibilityOption.choices.map(\.title))
        let defaults = AppearanceChoices()
        #expect(VisibilityOption.choices.map { defaults.showsVisibilitySymbol(for: $0.visibility) } == [false, true, true, true])
        var allOff = defaults
        for visibility in VisibilitySymbolSwitch.allCases { allOff[keyPath: visibility.stored] = false }
        #expect(allOff.showsVisibilitySymbol(for: .custom(.limited)))
    }

    /// 編集済みのアイコンは、既定では今までと同じ「*」の文字。種類を替えても、文字とアイコンの中身はそれぞれ残し、画面には選んでいる種類の中身だけを並べる。
    @Test func editedMarkKeepsBothContents() throws {
        #expect(AppearancePage.part(.edited).choices == AppearanceChoice.editedMarkChoices)
        var appearance = AppearanceChoices()
        #expect(appearance.editedMark == .text("*"))
        #expect(AppearanceChoice.editedMarkChoices.filter { $0.isShown(in: appearance) } == [.editedMarkStyle, .editedMarkText])
        appearance.editedMarkText = "✏️"
        appearance.editedMarkStyle = .symbol
        #expect(appearance.editedMark == .symbol("pencil"))
        #expect(AppearanceChoice.editedMarkChoices.filter { $0.isShown(in: appearance) } == [.editedMarkStyle, .editedMarkSymbol])
        appearance.editedMarkStyle = .text
        #expect(appearance.editedMark == .text("✏️"))
        let stored = try JSONEncoder().encode(appearance)
        #expect(AppearanceChoices(stored: stored).editedMark == .text("✏️"))
        appearance.editedMarkText = ""
        #expect(appearance.editedMark.isEmpty)
    }

    /// 「詳しい項目」だけの画面を作らない。折りたたむと画面が空になるため（docs/appearance.mdの「詳しい項目」）。
    @Test(arguments: AppearancePage.all)
    func noPageHasOnlyDetailItems(page: AppearancePage) {
        guard !page.detailValues.isEmpty else { return }
        #expect(!page.mainValues.isEmpty || !page.choices.isEmpty || !page.texts.isEmpty, "\(page)")
    }

    /// アバターの形は「アプリ全体」の角の丸さの1つの値で決まる。ほかの場所で形を持つと、場所ごとに角の丸さが食い違うため。
    /// 画面ごとに戻すと、その画面の数値と選択肢だけが親のプリセットの値に戻る。
    @MainActor @Test(.scratch) func resettingAPageLeavesOtherPages() {
        let settings = AppSettings(defaults: TestScratch.defaults("AppearancePageTests.resetPage"))
        let linkCard = AppearancePage.part(.linkCard)
        let body = AppearancePage.part(.body)
        settings.setValue(AppearanceCatalog.linkCardPadding.defaultValue + 4, for: AppearanceCatalog.linkCardPadding)
        settings.appearance.linkCardThumbnailSide = .right
        settings.setValue(AppearanceCatalog.bodyLineSpacing.defaultValue + 2, for: AppearanceCatalog.bodyLineSpacing)
        #expect(settings.isModified(linkCard) && settings.isModified(body))

        settings.reset(linkCard)

        #expect(!settings.isModified(linkCard))
        #expect(settings.value(of: AppearanceCatalog.linkCardPadding) == AppearanceCatalog.linkCardPadding.defaultValue)
        #expect(settings.appearance.linkCardThumbnailSide == .left)
        #expect(settings.isModified(body))
    }

    /// 「外観」の「引用」の「余白」の画面は、カードの内側の余白を4辺のボックスの図で並べ、4辺を別々に読む。既定値は4辺とも、1つの値だったときの既定値（段の8）。
    @MainActor @Test(.scratch) func quotePaddingHasFourSides() {
        #expect(AppearancePage.quoteBox.title == "余白")
        #expect(AppearancePage.quoteBox.paddingBoxes == [AppearanceCatalog.quotePadding])
        #expect(AppearancePage.quoteBox.mainValues.isEmpty && AppearancePage.quoteBox.detailValues.isEmpty)
        let settings = AppSettings(defaults: TestScratch.defaults("AppearancePageTests.quotePadding"))
        func box() -> QuotePartAppearance.Box { QuotePartAppearance.Box(AppearanceSource(settings: settings)) }
        #expect([box().paddingTop, box().paddingLeading, box().paddingBottom, box().paddingTrailing] == [8, 8, 8, 8])

        settings.setValue(2, for: AppearanceCatalog.xPostPaddingTop)
        settings.setValue(20, for: AppearanceCatalog.xPostPaddingTrailing)
        #expect([box().paddingTop, box().paddingLeading, box().paddingBottom, box().paddingTrailing] == [2, 8, 8, 20])
    }

    @MainActor @Test(.scratch) func avatarShapeFollowsTheAppWideCornerRatio() {
        let settings = AppSettings(defaults: TestScratch.defaults("AppearancePageTests.avatarShape"))
        #expect(AppearancePage.global.values == [AppearanceCatalog.avatarCornerRatio])
        func shape() -> AvatarShape { GlobalAppearance(AppearanceSource(settings: settings)).avatar.shape }
        #expect(shape() == .roundedSquare)

        settings.setValue(0.5, for: AppearanceCatalog.avatarCornerRatio)
        #expect(shape() == .circle)

        settings.setValue(0.35, for: AppearanceCatalog.avatarCornerRatio)
        #expect(shape().cornerRadius(side: 40) == 14)
    }

    @Test func avatarShapeKeepsTheRatioInRange() {
        #expect(AvatarShape(cornerRatio: 2) == .circle)
        #expect(AvatarShape(cornerRatio: -1).cornerRatio == 0)
        #expect(AvatarShape(cornerRatio: .nan) == .roundedSquare)
    }

    @Test(arguments: AppearancePage.all)
    func urlNameRoundTrips(page: AppearancePage) {
        #expect(AppearancePage(urlName: page.urlName) == page)
    }
}
