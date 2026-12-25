import Foundation
import SciaCore
import SciaTesting
import Testing
@testable import Scia

/// 投稿欄で書くアカウントの読み先。決まりはdocs/compose.mdの「ほかのアカウントで書く」にある。
@MainActor
@Suite(.failureState, .scratch)
struct ComposeSourceTests {
    /// 投稿欄のアバターは、そのアカウントのサーバーで読んだプロフィールのもの。別のアカウントのタイムラインで、そのサーバーが持つ古いアバターを受け取っていても替わらない。
    /// 「表示をカスタマイズ」で画像を変えていれば、変えた画像。
    @Test(arguments: [false, true])
    func avatarIsFromProfileReadOnItsOwnServer(isCustomized: Bool) async throws {
        let settings = AppSettings(
            store: SettingsStore(defaults: TestScratch.defaults("ComposeSourceTests"), userDisplayImageDirectory: TestScratch.url("ComposeSourceTests")),
            target: .scope(.app)
        )
        let reader = try SessionHarness.credential(), writer = try SessionHarness.credential()
        let readerSettings = settings.forAccount(reader.handle), writerSettings = settings.forAccount(writer.handle)
        writerSettings.setUserDisplayDomain("other.example")
        let old = try #require(URL(string: "https://example.social/old.png")), new = try #require(URL(string: "https://other.example/new.png"))
        let profile = Account(id: writer.accountID, username: writer.username, acct: writer.username, displayName: "Bob", avatar: new)
        settings.userDisplays.receive(Account(id: "77", username: writer.username, acct: "\(writer.username)@other.example", displayName: "Bob", avatar: old), in: readerSettings)
        if isCustomized {
            try settings.userDisplays.save(UserDisplayRule(), for: profile, in: writerSettings, imageData: Data([1]))
        }
        let source = ComposeSource(
            credential: writer,
            makeCompletionSources: { .unavailable },
            displaySettings: writerSettings,
            loadDisplayDomain: nil,
            defaults: { (nil, nil) },
            profile: profile,
            loadProfile: { profile }
        )

        let expected = isCustomized ? settings.userDisplays.display(of: profile, in: writerSettings).customAvatar : new
        #expect(expected?.isFileURL == isCustomized)
        #expect(source.avatarURL == expected)
        #expect(await source.loadAvatarURL() == expected)
    }
}
