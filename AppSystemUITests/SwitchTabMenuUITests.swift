import XCTest

/// 切り替えタブの長押しメニューが、投稿欄の下端より上に表示されるかを検証する。
/// メニューの位置は`ContextMenuPositioner`がUIKitの非公開の内部構造からメニューを特定して調整している。iOSのアップデートで構造が変わると、
/// メニューが見つからず丸いボタンに重なる位置のまま表示される。ユニットテストではUIKitの実際のメニューを出せないため、UIテストで長押しして確認する。
/// ダミーセッションで、切り替えタブにローカルと連合を入れた状態で開始する。
final class SwitchTabMenuUITests: XCTestCase {
    @MainActor
    func testMenuSitsAboveComposer() throws {
        // 切り替えタブを独立させ、長押しでメニューを出す仕様はiOS 27以降のみ。
        guard #available(iOS 27.0, *) else {
            throw XCTSkip("切り替えタブを長押しして出すメニューは、iOS 27以降にしかない")
        }
        let app = XCUIApplication()
        // 端末に保存した設定があると、タブ構成の起動引数は読まれない。最後に見ていたタブが検索だと、切り替えタブも出ない。どちらも残っていない保存先で起動する。
        // 設定は起動引数でも渡せる。ダミーセッションのアカウントのタブ構成を、ホームと通知が通常タブ、ローカルと連合が切り替えタブになるよう指定する。
        app.launchArguments = [
            "-usesTestDefaults", "YES",
            "-account.@me@dummy.invalid/tabLayout", "(item:home, item:notifications, more, item:local, item:federated)",
            "-account.@me@dummy.invalid/switchTabItem", "local",
        ]
        app.launch()
        try app.open(XCTUnwrap(URL(string: "scia-debug://dummy-session")))
        // 端末で初めてURLを送ったときは、システムが「“Scia”で開きますか？」と聞く。
        let open = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["開く"]
        if open.waitForExistence(timeout: 3) {
            open.tap()
        }

        let switchTab = app.tabBars.buttons["ローカル"]
        XCTAssertTrue(switchTab.waitForExistence(timeout: 10), "切り替えタブが出ていない")
        switchTab.press(forDuration: 1)

        // 2項目のメニューで、下の項目は「連合」。タブバーには連合のタブが存在しないため、メニュー項目だけにマッチする。
        let lastItem = app.buttons["連合"]
        XCTAssertTrue(lastItem.waitForExistence(timeout: 5), "長押しでメニューが出ない")
        let composer = app.buttons["投稿欄"]
        XCTAssertTrue(composer.exists, "投稿欄が出ていない")
        XCTAssertLessThanOrEqual(lastItem.frame.maxY, composer.frame.maxY, "メニューが投稿欄より下に出ている。iOSの更新でContextMenuPositionerがメニューを見つけられなくなった")
    }
}
