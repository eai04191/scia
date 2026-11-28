import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// プリセットが持つ通知のレイアウト（docs/notification-layout.mdの「プリセットとの関係」と「ファイル」）。
@Suite(.scratch)
@MainActor
struct NotificationLayoutSettingsTests {
    private func settings(_ name: String) -> AppSettings {
        AppSettings(defaults: TestScratch.defaults("NotificationLayoutSettingsTests.\(name)"))
    }

    private static let layout = NotificationLayout(name: "見出しだけ", root: .stack(NotificationLayout.Stack(axis: .horizontal, gap: .level(.s1), children: [
        .part(.symbol, length: .fit),
        .part(.header),
    ])))

    @Test func standardIsTheDefault() {
        #expect(settings("default").notificationLayout == .standard)
    }

    /// 置き換えると、投稿のレイアウトは変えずに、編集しているプリセットの通知のレイアウトだけが変わり、「外観」の「通知」を変えた項目になる。
    @Test func replacingChangesOnlyTheNotificationLayout() throws {
        let settings = settings("replace")
        settings.notificationLayout = Self.layout
        #expect(settings.notificationLayout == Self.layout)
        #expect(settings.postLayout == .standard)
        #expect(settings.isNotificationLayoutModified)
        #expect(!settings.isPostLayoutModified)
        #expect(settings.isModified(.notificationAppearance))
        settings.resetNotificationAppearance()
        #expect(settings.notificationLayout == .standard)
    }

    /// ファイルの形には通知のレイアウトであることを書き、読み戻すと同じレイアウトになる。
    @Test func writtenFileReadsBack() throws {
        let data = PostLayoutFile.write(Self.layout)
        #expect(try PostLayoutFile.read(data, as: NotificationLayoutPart.self).get() == Self.layout)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["kind"] as? String == "notification")
    }

    /// 投稿のレイアウトを通知のレイアウトとして、通知のレイアウトを投稿のレイアウトとして書こうとすると、どちらも変えずに失敗する。
    @Test func layoutOfTheOtherKindIsRejected() {
        let settings = settings("kind")
        #expect(!settings.setLayoutText(String(decoding: PostLayoutFile.write(PostLayout.compact), as: UTF8.self), as: NotificationLayoutPart.self))
        #expect(!settings.setLayoutText(String(decoding: PostLayoutFile.write(Self.layout), as: UTF8.self), as: PostLayoutPart.self))
        #expect(settings.notificationLayout == .standard)
        #expect(settings.postLayout == .standard)
    }

    /// 組み込みのレイアウトは、ファイルに書いて読み戻しても変わらない。
    @Test func standardSurvivesWritingAndReading() throws {
        #expect(try PostLayoutFile.read(PostLayoutFile.write(NotificationLayout.standard), as: NotificationLayoutPart.self).get() == .standard)
    }
}

/// 「外観」の「通知」の部品とグループの画面（docs/notification-layout.mdの「「外観」の「通知」の項目」）。
@MainActor
struct NotificationAppearancePageTests {
    /// どの項目も、どれか1つの画面にだけ並ぶ。部品の画面に分けたときに、どこにも並ばない項目を作らないため。
    @Test func everyValueAppearsOnExactlyOnePage() {
        let listed = NotificationAppearancePage.all.flatMap(\.values).map(\.id)
        #expect(listed.sorted() == NotificationAppearanceCatalog.values.map(\.id).sorted())
    }

    /// 通知の行の余白は通知の値で決め、投稿の行の余白を変えても変わらない。人の行は、投稿の行の余白に従ったまま（docs/appearance.mdの「「外観」の「通知」」）。
    @Test(.scratch) func notificationRowPaddingDoesNotFollowPosts() {
        let settings = AppSettings(defaults: TestScratch.defaults("NotificationAppearancePageTests.rowPadding"))
        func row() -> NotificationPartAppearance.Row { NotificationPartAppearance.Row(AppearanceSource(settings: settings)) }
        func account() -> AccountRowAppearance { AccountRowAppearance(AppearanceSource(settings: settings)) }
        let post = AppearanceCatalog.rowPadding.values
        let notification = NotificationAppearanceCatalog.rowPadding.values
        #expect(notification.map { settings.value(of: $0) } == post.map { settings.value(of: $0) })

        settings.setValue(30, for: AppearanceCatalog.rowPaddingTop)
        settings.setValue(30, for: AppearanceCatalog.rowPaddingLeading)
        #expect(row().paddingTop == NotificationAppearanceCatalog.rowPaddingTop.defaultValue)
        #expect(row().paddingLeading == NotificationAppearanceCatalog.rowPaddingLeading.defaultValue)
        #expect(account().margins.paddingTop == 30)

        settings.setValue(5, for: NotificationAppearanceCatalog.rowPaddingBottom)
        settings.setValue(7, for: NotificationAppearanceCatalog.rowPaddingTrailing)
        #expect(row().paddingBottom == 5)
        #expect(row().paddingTrailing == 7)
        #expect(account().margins.paddingBottom == settings.value(of: AppearanceCatalog.rowPaddingBottom))
    }

    /// 「余白」の画面には、4辺の余白をボックスの図で並べ、数値の行には重ねて並べない。
    @Test func rowPageShowsPaddingAsBox() {
        let page = NotificationAppearancePage.group("row")
        #expect(page.paddingBoxes == [NotificationAppearanceCatalog.rowPadding])
        #expect(page.mainValues.allSatisfy { !NotificationAppearanceCatalog.rowPadding.values.contains($0) })
    }
}
