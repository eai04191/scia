import SciaTesting
import Testing
@testable import SciaCore

/// 「投稿の見た目」の画面の単位。決まりはdocs/appearance.mdの「項目の並び」にある。
struct AppearancePageTests {
    /// どの数値の項目も、「投稿の見た目」と「引用の見た目」を合わせて、ちょうど1つの画面に並ぶ。いくつもの部品に効く項目を作ると、部品ごとに変えられなくなるため。
    @Test func everyValueBelongsToExactlyOnePage() {
        for value in AppearanceCatalog.values {
            let pages = (AppearancePage.all + AppearancePage.quoteAll).filter { $0.values.contains(value) }
            #expect(pages.count == 1, "\(value.id): \(pages)")
        }
    }

    /// 「通知の見た目」のテキストの選択肢は、通知の画面に並ぶ（`AppearanceTextTests`）。
    @Test func everyChoiceBelongsToExactlyOnePage() {
        let notificationChoices = Set(AppearanceTexts.notification.flatMap(\.emojiChoices))
        for choice in AppearanceChoice.allCases where !notificationChoices.contains(choice) {
            let pages = (AppearancePage.all + AppearancePage.quoteAll).filter { $0.choices.contains(choice) }
            #expect(pages.count == 1, "\(choice): \(pages)")
        }
    }

    /// 投稿の部品の外にも効く選択肢は、部品の画面に置かず、分類「アプリ全体」に置く。
    @Test func appWideChoicesAreNotOnPartPages() {
        let appWide = AppearancePage.group(AppearanceCatalog.appGroupID).choices
        #expect(Set(appWide) == [.glyphLanguage, .emojiStyle, .animatesCustomEmojis, .animatesAvatars])
    }

    /// 「詳しい項目」だけの画面を作らない。畳むと画面が空になるため（docs/appearance.mdの「詳しい項目」）。
    @Test(arguments: AppearancePage.all)
    func noPageHasOnlyDetailItems(page: AppearancePage) {
        guard !page.detailValues.isEmpty else { return }
        #expect(!page.mainValues.isEmpty || !page.choices.isEmpty || !page.texts.isEmpty, "\(page)")
    }

    /// アイコンの形は「アプリ全体」の角の丸みの1つの値で決まる。ほかの場所で形を持つと、場所ごとに角の丸さが食い違うため。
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

    @MainActor @Test(.scratch) func avatarShapeFollowsTheAppWideCornerRatio() {
        let settings = AppSettings(defaults: TestScratch.defaults("AppearancePageTests.avatarShape"))
        #expect(AppearancePage.group(AppearanceCatalog.appGroupID).values == [AppearanceCatalog.avatarCornerRatio])
        #expect(settings.avatarShape == .roundedSquare)

        settings.setValue(0.5, for: AppearanceCatalog.avatarCornerRatio)
        #expect(settings.avatarShape == .circle)

        settings.setValue(0.35, for: AppearanceCatalog.avatarCornerRatio)
        #expect(settings.avatarShape.cornerRadius(side: 40) == 14)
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
