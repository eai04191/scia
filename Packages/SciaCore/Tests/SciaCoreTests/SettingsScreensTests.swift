import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// 設定画面に何を、どの順で、どのような名前で並べるかの定義。各UIはこの定義を描画するため、行の漏れや遷移先の不整合がないか検証する。
@Suite(.scratch)
@MainActor
struct SettingsScreensTests {
    private func pages(in sections: [SettingsSection]) -> [SettingsPage] {
        sections.flatMap(\.rows).compactMap { row in
            if case .page(let page) = row { page } else { nil }
        }
    }

    private func items(in sections: [SettingsSection]) -> [SettingsItem] {
        sections.flatMap(\.rows).compactMap { row in
            if case .item(let item) = row { item } else { nil }
        }
    }

    @Test func rootListsAccountSettingsUnderHandle() {
        let sections = SettingsPage.rootSections(handle: "@alice@example.social")

        #expect(sections.map(\.header) == ["@alice@example.social", nil, nil, nil, nil])
        #expect(sections.map { $0.rows.map(\.title) } == [["アカウント", "タブ"], ["アカウントを管理"], ["プリセット"], ["表示", "操作", "作成", "アプリのアイコン"], ["ストレージ", "情報"]])
    }

    /// サブ画面へ遷移する行は、`path`上でその画面の1つ手前に位置する親画面にのみ配置する。食い違うと、URLで開いたときと行から遷移したときで戻り先が変わってしまう。
    @Test func pageRowsMatchPaths() throws {
        for page in pages(in: SettingsPage.rootSections(handle: "")) {
            #expect(page.path == [page], "\(page)")
        }
        for parent in SettingsPage.allCases {
            for child in pages(in: parent.sections ?? []) {
                #expect(child.path.dropLast().last == parent, "\(parent)に\(child)を並べています")
            }
        }
    }

    /// すべての画面がトップ画面からたどって開ける。セクションを持つ画面の行、対象操作の画面、またはストレージ画面の導線に存在する。
    @Test func everyPageIsReachable() {
        var reachable = Set(pages(in: SettingsPage.rootSections(handle: "")))
        for page in SettingsPage.allCases {
            reachable.formUnion(pages(in: page.sections ?? []))
            if let screen = ObjectActionsScreen(page) {
                reachable.formUnion([screen.menu, screen.actionBar].compactMap(\.self) + screen.swipes.map(\.page))
            }
        }
        // 接続の状態とキャッシュ詳細は値と一緒に表示する画面のため、導線は画面内にある。プリセットの選択と管理はプリセット画面の行から、編集は管理画面の行から、比較は管理画面のメニューから開く。
        reachable.formUnion([.connectionTimelines, .viewedMediaCache, .prefetchedMediaCache, .presetManagement, .presetEditor, .presetComparison, .appPreset, .accountPreset])

        #expect(Set(SettingsPage.allCases).subtracting(reachable).isEmpty)
    }

    /// 項目は、どれか1つの画面にだけ並べる。
    @Test func everyItemIsListedOnce() {
        let listed = SettingsPage.allCases.flatMap { items(in: $0.sections ?? []) }

        #expect(listed.sorted { $0.rawValue < $1.rawValue } == SettingsItem.allCases.sorted { $0.rawValue < $1.rawValue })
    }

    /// メニュー編集画面へ遷移する行は、対象画面内では短く「メニュー」と表示し、遷移先画面のタイトルには何のメニューかを明記する。
    @Test func menuRowIsShortInsideObjectScreen() throws {
        let screen = try #require(ObjectActionsScreen(.userActions))
        let menu = try #require(screen.menu)

        #expect(menu.rowTitle == "メニュー")
        #expect(menu.title == "ユーザーのメニュー")
        #expect(screen.noMenuFooter() == deviceWording("タップでも長押しでもメニューを開かないため、ユーザーのメニューにしかない操作は使えません。"))
    }

    /// 投稿のみがアクションバー、スワイプ、およびアクションバー表示時の投稿メニュー設定を持つ。引用投稿と通知は独自のメニューを持たない。
    @Test func onlyStatusScreenHasActionBarAndSwipes() throws {
        let status = try #require(ObjectActionsScreen(.statusActions))
        let quoted = try #require(ObjectActionsScreen(.quotedStatusActions))

        #expect(status.actionBar == .statusActionBar)
        #expect(status.swipes == [.leading, .trailing])
        #expect(status.toggles == [.actionBarItemsInMenu, .actionBarLongPressItemsInMenu])
        #expect(quoted.menu == nil && quoted.actionBar == nil && quoted.swipes.isEmpty && quoted.toggles.isEmpty)
        #expect(ObjectActionsScreen(.display) == nil)
    }

    /// 対象エンティティの名前は、その対象操作画面のタイトルと一致する。
    @Test func objectEntityTitleIsItsScreenTitle() {
        #expect(ObjectEntity.status.title == SettingsPage.statusActions.title)
        #expect(ObjectEntity.externalPost.title == "ほかのサービスの投稿")
    }

    /// 先頭側（leading）は、LTR言語では右スワイプで表示する。RTL言語では方向と名称を入れ替える。
    @Test func swipeTitleFollowsLayoutDirection() {
        #expect(SettingsPage.statusLeadingSwipe.title(isRightToLeft: false) == "右にスワイプ")
        #expect(SettingsPage.statusLeadingSwipe.title(isRightToLeft: true) == "左にスワイプ")
        #expect(SettingsPage.statusTrailingSwipe.title(isRightToLeft: false) == "左にスワイプ")
    }

    @Test func swipeSummaryListsAssignedItems() {
        #expect(MenuLayout<PostSwipeItem>(tokens: []).swipeSummary == TextLists.ItemList(single: "なし"))
    }

    /// 選択式の項目はどれか1つのグループにのみ配置する。
    /// テキストの選択肢はグループに配置せず、テキスト定義から生成する（docs/appearance.mdの「テキスト」）。公開範囲アイコンのスイッチと編集済みアイコンの選択肢は、各パーツの画面に配置する。
    @Test func everyAppearanceChoiceBelongsToOneGroup() {
        let listed = AppearanceCatalog.groups.flatMap { AppearanceChoice.choices(inGroup: $0.id) } + AppearanceChoice.visibilitySymbolChoices + AppearanceChoice.editedMarkChoices + AppearanceTexts.all.flatMap(\.emojiChoices)

        #expect(listed.count == AppearanceChoice.allCases.count)
        #expect(Set(listed) == Set(AppearanceChoice.allCases))
    }

    /// 選択肢はインデックスで読み書きし、選んだ値が設定に保存される。
    @Test func appearanceOptionsReadAndWriteSettings() throws {
        let settings = AppSettings(defaults: TestScratch.defaults("SettingsScreensTests.options"))
        guard case .options(let options) = AppearanceChoice.linkCardThumbnailSide.control else {
            Issue.record("リンクカードの画像の位置が、選択肢から選ぶ項目になっていません")
            return
        }
        #expect(options.titles == ["左", "右"])
        #expect(options.selectedIndex(settings) == 0)

        options.select(1, settings)

        #expect(settings.appearance.linkCardThumbnailSide == .right)
        #expect(options.selectedIndex(settings) == 1)
    }

    /// 選択式の項目を個別に変更すると、その項目だけが変更済み状態になり、リセットすると既定値に戻る。
    @Test(arguments: AppearanceChoice.allCases)
    func changedChoiceIsModifiedUntilReset(_ choice: AppearanceChoice) {
        let settings = AppSettings(defaults: TestScratch.defaults("SettingsScreensTests.modified.\(choice)"))
        #expect(!settings.isModified(choice))

        switch choice.control {
        case .toggle(let keyPath): settings[keyPath: keyPath].toggle()
        case .options(let options): options.select(options.selectedIndex(settings) == 0 ? 1 : 0, settings)
        case .text(let keyPath), .symbol(let keyPath): settings[keyPath: keyPath] += "x"
        }

        #expect(AppearanceChoice.allCases.filter(settings.isModified) == [choice])
        // 「外観」の「引用」「通知」「全体」に配置する選択肢は、「投稿」ではなく、それぞれが配置された画面の外観を変更した扱いになる。
        let isQuoteChoice = AppearancePage.quoteChoices.contains(choice)
        let isNotificationChoice = NotificationAppearancePage.all.contains { $0.choices.contains(choice) }
        let isGlobalChoice = AppearancePage.global.choices.contains(choice)
        #expect(settings.isAppearanceModified == !(isQuoteChoice || isNotificationChoice || isGlobalChoice))
        #expect(settings.isModified(.global) == isGlobalChoice)
        #expect(settings.isQuoteAppearanceModified == isQuoteChoice)
        #expect(settings.isNotificationAppearanceModified == isNotificationChoice)

        settings.reset(choice)

        #expect(settings.appearance == AppearanceChoices())
    }

    /// グループは選択式の項目だけを変更した場合も変更済みになる。
    @Test func groupIsModifiedByChoiceAlone() throws {
        let settings = AppSettings(defaults: TestScratch.defaults("SettingsScreensTests.modifiedGroup"))
        let linkCard = try #require(AppearanceCatalog.groups.first { $0.id == "linkCard" })
        let media = try #require(AppearanceCatalog.groups.first { $0.id == "media" })

        settings.appearance.showsLinkCardImage = false

        #expect(settings.isAppearanceGroupModified(linkCard))
        #expect(!settings.isAppearanceGroupModified(media))
    }

    /// アニメーションを再生するかは、「アカウント設定に従う」「オン」「オフ」から選び、既定は「アカウント設定に従う」。
    /// 選んだあとに「アカウント設定に従う」へ戻せる（docs/preset.md）。
    @Test func animationChoiceFollowsAccountUntilChosen() {
        let settings = AppSettings(defaults: TestScratch.defaults("SettingsScreensTests.animations"))
        guard case .options(let options) = AppearanceChoice.animatesAvatars.control else {
            Issue.record("アバターのアニメーションが、選ぶメニューになっていません")
            return
        }
        #expect(options.titles == ["アカウント設定に従う", "オン", "オフ"])
        #expect(options.selectedIndex(settings) == 0)

        options.select(2, settings)
        #expect(settings.appearance.animatesAvatars == false)
        options.select(0, settings)
        #expect(settings.appearance.animatesAvatars == nil)
        #expect(options.selectedIndex(settings) == 0)
    }

    /// 違和感レポートは、データがないときは内訳にも削除ボタンにも表示しない。ほかの項目は空でも表示する。
    @Test func emptyDiscomfortReportsAreHidden() {
        #expect(!StorageBreakdown.Category.discomfortReports.isShown(bytes: 0))
        #expect(StorageBreakdown.Category.discomfortReports.isShown(bytes: 1))
        #expect(StorageBreakdown.Category.discomfortReports.isShown(bytes: nil))
        #expect(StorageBreakdown.Category.networkCache.isShown(bytes: 0))
    }
}
