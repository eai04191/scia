import SciaCore
import Testing
import SciaTesting
import TextKit2Label
import UIKit
@testable import Scia

/// 投稿内の引用カードの挙動を確認する。仕様は`docs/quote.md`にある。
@MainActor
@Suite(.scratch, .serialized, .failureState)
struct TimelineQuoteTests {
    private let quotedAccount = Account(id: "9", username: "bob", acct: "bob@remote.example", displayName: "Bob", avatar: URL(string: "https://remote.example/a.png"))

    private func quoted(_ id: String, spoilerText: String = "", media: [MediaAttachment] = []) -> Status {
        Status(id: id, createdAt: Date(timeIntervalSince1970: 0), account: quotedAccount, content: "<p>引用元の本文</p>", spoilerText: spoilerText, url: nil, mediaAttachments: media, sensitive: !media.isEmpty)
    }

    private func quoting(_ base: Status, _ quote: Quote) -> Status {
        Status(
            id: base.id,
            createdAt: base.createdAt,
            account: base.account,
            content: #"<p class="quote-inline">RE: <a href="https://remote.example/@bob/1">remote.example/@bob/1</a></p><p>引用した本文</p>"#,
            spoilerText: "",
            url: nil,
            quote: quote
        )
    }

    private func post(in harness: TimelineHarness, of id: Status.ID) -> PostContentView? {
        harness.visibleCell(of: .status(id))?.contentView as? PostContentView
    }

    private func configuration(in harness: TimelineHarness, of id: Status.ID) -> PostContentConfiguration? {
        post(in: harness, of: id)?.configuration as? PostContentConfiguration
    }

    /// 引用元をカードで出し、本文からは互換のための`RE: <リンク>`を除く。
    @Test func showsQuotedStatusAndDropsQuoteInline() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let status = quoting(statuses[0], Quote(state: "accepted", quotedStatus: quoted("q1")))
        harness.setStatuses([status] + statuses.dropFirst())

        let configuration = try #require(configuration(in: harness, of: status.id))
        #expect(configuration.body.string == "引用した本文")
        let embed = try #require(configuration.embed)
        #expect(embed.name?.string.contains("Bob") == true)
        #expect(embed.text.string == "引用元の本文")
        #expect(embed.isPressable)
        #expect(post(in: harness, of: status.id)?.embed != nil)
    }

    /// 表示できない引用元は、投稿者の行を出さずに理由だけを表示し、タップを受けずに行へ渡す。
    @Test func unavailableQuoteIsPlaceholderPassingTouchesToRow() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let status = quoting(statuses[0], Quote(state: "deleted"))
        harness.setStatuses([status] + statuses.dropFirst())

        let configuration = try #require(configuration(in: harness, of: status.id))
        let embed = try #require(configuration.embed)
        #expect(embed.name == nil && embed.avatar == nil)
        #expect(embed.text.string == "引用元の投稿は削除されました")
        #expect(!embed.isPressable)
        let view = try #require(post(in: harness, of: status.id)?.embed)
        #expect(view.hitTest(CGPoint(x: view.bounds.midX, y: view.bounds.midY), with: nil) == nil)
    }

    /// ミュートしている人の引用元は、選択して開くまで出さない。開いても、選択した行の画面上の位置は動かない。
    @Test func revealingMutedQuoteKeepsRowPosition() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let status = quoting(statuses[1], Quote(state: "muted_account", quotedStatus: quoted("q1")))
        harness.setStatuses([statuses[0], status] + statuses.dropFirst(2))
        try harness.scroll(to: .status(status.id), at: .centeredVertically)
        let y = try #require(harness.windowMinY(of: .status(status.id)))
        #expect(configuration(in: harness, of: status.id)?.embed?.name == nil)

        harness.viewController.revealQuote(of: status, keeping: .status(status.id))

        #expect(configuration(in: harness, of: status.id)?.embed?.name != nil)
        #expect(harness.windowMinY(of: .status(status.id)) == y)
    }

    /// 引用元の注意書きは、引用元の投稿ごとに開閉し、カードの中で本文を出し入れする。開閉しても、選択した行の画面上の位置は動かない。
    @Test func togglingQuotedSpoilerExpandsInsideEmbed() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let source = quoted("q1", spoilerText: "ネタバレ")
        let status = quoting(statuses[1], Quote(state: "accepted", quotedStatus: source))
        harness.setStatuses([statuses[0], status] + statuses.dropFirst(2))
        try harness.scroll(to: .status(status.id), at: .centeredVertically)
        let y = try #require(harness.windowMinY(of: .status(status.id)))
        #expect(configuration(in: harness, of: status.id)?.embed?.spoiler?.isCollapsed == true)

        harness.viewController.toggleSpoiler(of: source, keeping: .status(status.id))

        #expect(configuration(in: harness, of: status.id)?.embed?.spoiler?.isCollapsed == false)
        #expect(harness.windowMinY(of: .status(status.id)) == y)
    }

    /// 引用元の閲覧注意の画像は、引用元の投稿のぼかしとして外し、引用している行を再描画する。
    @Test func revealingQuotedMediaRedrawsQuotingRow() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let image = MediaAttachment(
            id: "m1",
            type: .image,
            url: URL(string: "https://files.example.social/original/m1.png"),
            previewUrl: URL(string: "https://files.example.social/small/m1.png"),
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 400, height: 300))
        )
        let source = quoted("q1", media: [image])
        let status = quoting(statuses[0], Quote(state: "accepted", quotedStatus: source))
        harness.setStatuses([status] + statuses.dropFirst())
        #expect(configuration(in: harness, of: status.id)?.embed?.media?.isCovered == true)

        harness.viewController.revealMedia(of: source)

        #expect(configuration(in: harness, of: status.id)?.embed?.media?.isCovered == false)
    }

    /// 投稿の添付ファイルを本文の右に重ねる並べ方でも、引用とXの投稿を本文の下にする設定なら、引用元の添付ファイルは本文の下に並べる。
    @Test func quotedMediaStaysBelowBodyWhenEmbedsAreBelow() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.appearance.mediaArrangement = .besideBody
        harness.settings.appearance.embedMediaArrangement = .belowBody
        let status = quotingImage(in: harness)

        #expect(configuration(in: harness, of: status.id)?.embed?.media?.arrangement == .grid)
    }

    /// 投稿の添付ファイルを本文の下に並べていても、引用とXの投稿を本文の右にする設定なら、引用元の添付ファイルだけを重ねて出す。
    @Test func quotedMediaIsBesideBodyWhilePostMediaIsBelow() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.appearance.mediaArrangement = .belowBody
        harness.settings.appearance.embedMediaArrangement = .besideBody
        let status = quotingImage(in: harness)

        let side = harness.settings.value(of: AppearanceCatalog.mediaBesideSide)
        #expect(configuration(in: harness, of: status.id)?.embed?.media?.arrangement == .stack(side: side))
    }

    /// 投稿と同じ並べ方の既定で、投稿を本文の右にしていれば、引用元の添付ファイルもカードの本文の右に重ね、本文はその分をあけて折り返す。カードはサムネイルの分だけ伸びる。
    @Test func quotedMediaFollowsPostBesideBodyByDefault() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.appearance.mediaArrangement = .besideBody
        let status = quotingImage(in: harness)

        let content = try #require(configuration(in: harness, of: status.id)?.embed)
        let side = harness.settings.value(of: AppearanceCatalog.mediaBesideSide)
        #expect(content.media?.arrangement == .stack(side: side))
        #expect(content.media?.stackSeed == "q1")
        let embed = try #require(post(in: harness, of: status.id)?.embed)
        embed.layoutIfNeeded()
        let grid = try #require(embed.mediaGrid)
        let body = try #require(embed.subviews.compactMap { $0 as? LinkLabel }.last { !$0.isHidden })
        #expect(grid.frame.size == CGSize(width: side, height: side))
        #expect(abs(grid.frame.maxX - (embed.bounds.width - content.padding.trailing)) < 0.5)
        #expect(body.frame.maxX <= grid.frame.minX - content.innerSpacing + 0.5, "本文がサムネイルの分をあけていません")
        #expect(grid.frame.minY < body.frame.maxY, "サムネイルが本文の横に並んでいません")
        #expect(embed.bounds.height >= grid.frame.maxY + content.padding.bottom - 0.5, "カードがサムネイルの分だけ伸びていません")
    }

    /// 右に並べる大きさと本文とのあいだを上限にしても、カードの中のサムネイルと間隔はカードの内側の半分までに縮め、本文の幅を残す。
    @Test func quotedBesideMediaLeavesRoomForBody() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.appearance.mediaArrangement = .besideBody
        harness.settings.setValue(AppearanceCatalog.mediaBesideSide.range.upperBound, for: AppearanceCatalog.mediaBesideSide)
        let status = quotingImage(in: harness)

        let content = try #require(configuration(in: harness, of: status.id)?.embed)
        let embed = try #require(post(in: harness, of: status.id)?.embed)
        embed.layoutIfNeeded()
        let grid = try #require(embed.mediaGrid)
        let body = try #require(embed.subviews.compactMap { $0 as? LinkLabel }.last { !$0.isHidden })
        let inner = embed.bounds.width - content.padding.leading - content.padding.trailing
        #expect(grid.frame.width == grid.frame.height)
        #expect(grid.frame.width + content.innerSpacing <= inner / 2 + 0.5, "サムネイルと間隔がカードの内側の半分を超えています")
        #expect(abs(body.frame.width - (inner - grid.frame.width - content.innerSpacing)) < 0.5, "本文がサムネイルの分だけをあけていません")
    }

    /// カードの中は、引用のレイアウトだけで決める（docs/quote-layout.mdの「範囲」）。外側の投稿のレイアウトにメディアを置かなくても、カードのサムネイルは出し、
    /// 引用のレイアウトに置かなかったアバターは出さない。
    @Test func embedFollowsQuoteLayoutOnly() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.postLayout = PostLayout.standard.removing([.media])
        harness.settings.quoteLayout = QuoteLayout(root: .stack(QuoteLayout.Stack(axis: .vertical, gap: .level(.s2), children: [
            .part(.body, length: .fit),
            .part(.name, length: .fit),
            .part(.media, length: .fit),
        ])))
        let status = quotingImage(in: harness)

        let content = try #require(configuration(in: harness, of: status.id)?.embed)
        #expect(content.avatar == nil)
        #expect(content.media != nil)
        let embed = try #require(post(in: harness, of: status.id)?.embed)
        embed.layoutIfNeeded()
        let body = try #require(embed.subviews.compactMap { $0 as? LinkLabel }.last { !$0.isHidden })
        let name = try #require(embed.subviews.first { ($0 as? EmojiLabel)?.attributedText?.string.contains("Bob") == true && !$0.isHidden })
        #expect(body.frame.maxY <= name.frame.minY, "本文を名前より上に置いていません")
        #expect(try #require(embed.mediaGrid).frame.minY >= name.frame.maxY)
    }

    /// 引用の名前の中に置いた本文のリンクは選択できる。リンクの外の選択は、今までどおりカードが受ける（docs/text-container.mdの「インラインの子」）。
    @Test func linkInBodyInQuoteNameOpens() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.quoteLayout = QuoteLayout(root: .stack(QuoteLayout.Stack(axis: .vertical, children: [
            QuoteLayout.Child(.part(.name), length: .fit, inlineGap: .level(.s1), trailingInline: [.part(.body)]),
        ])))
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let source = Status(id: "q1", createdAt: Date(timeIntervalSince1970: 0), account: quotedAccount, content: #"<p>見て <a href="https://example.com/a">example.com/a</a></p>"#, spoilerText: "", url: nil)
        let status = quoting(statuses[0], Quote(state: "accepted", quotedStatus: source))
        harness.setStatuses([status] + statuses.dropFirst())
        let embed = try #require(post(in: harness, of: status.id)?.embed)
        embed.layoutIfNeeded()
        var opened: [RichText.LinkDestination] = []
        embed.onOpenLink = { opened.append($0) }
        let name = try #require(embed.subviews.compactMap { $0 as? LinkLabel }.first { !$0.isHidden && $0.attributedText?.string.contains("Bob") == true })
        let text = try #require(name.attributedText)
        let layout = name.textLayout(of: text)
        let storage = layout.contentStorage
        func center(of substring: String) throws -> CGPoint {
            let range = (text.string as NSString).range(of: substring)
            let start = try #require(storage.location(storage.documentRange.location, offsetBy: range.location))
            let end = try #require(storage.location(start, offsetBy: range.length))
            var segment: CGRect?
            layout.layoutManager.enumerateTextSegments(in: try #require(NSTextRange(location: start, end: end)), type: .standard, options: []) { _, frame, _, _ in
                segment = frame
                return false
            }
            let frame = try #require(segment)
            return CGPoint(x: frame.midX, y: frame.midY)
        }

        let link = try center(of: "example.com/a")
        #expect(embed.hitTest(name.convert(link, to: embed), with: nil) is LinkHitArea)
        name.openLink(try #require(name.link(at: link)))
        #expect(opened == [.url(try #require(URL(string: "https://example.com/a")))])
        #expect(embed.hitTest(name.convert(try center(of: "見て"), to: embed), with: nil) === embed)
    }

    /// 外側の投稿のレイアウトに注意書きを置かなくても、引用のレイアウトに置けば、カードの注意書きを出す。
    @Test func embedSpoilerDoesNotFollowPostLayout() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.postLayout = PostLayout.standard.removing([.spoiler])
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let status = quoting(statuses[0], Quote(state: "accepted", quotedStatus: quoted("q1", spoilerText: "注意")))
        harness.setStatuses([status] + statuses.dropFirst())

        let embed = try #require(configuration(in: harness, of: status.id)?.embed)
        #expect(embed.spoiler != nil)
    }

    /// 警告は、注意書きの開閉で子を外したあとに補う。警告のない引用のレイアウトで、どの部品も「注意書きを開いたとき」のコンテナに入れても、警告は残る。
    @Test func filterWarningSurvivesCollapsedContainer() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let collapsing = QuoteLayout.Child(.stack(QuoteLayout.Stack(axis: .vertical, children: [.part(.body, length: .fit), .part(.media, length: .fit)])), visibility: .spoilerOpened)
        harness.settings.quoteLayout = QuoteLayout(root: .stack(QuoteLayout.Stack(axis: .vertical, children: [.part(.name, length: .fit), collapsing])))
        #expect(harness.viewController.quoteLayout(spoilerOpened: false).parts.contains(.filterWarning))
    }

    /// 引用元に画像を1つ付けた投稿をタイムラインの先頭に追加する。
    private func quotingImage(in harness: TimelineHarness) -> Status {
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let image = MediaAttachment(
            id: "m1",
            type: .image,
            url: URL(string: "https://files.example.social/original/m1.png"),
            previewUrl: URL(string: "https://files.example.social/small/m1.png"),
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 400, height: 300))
        )
        let status = quoting(statuses[0], Quote(state: "accepted", quotedStatus: quoted("q1", media: [image])))
        harness.setStatuses([status] + statuses.dropFirst())
        return status
    }

    /// 引用元がさらに引用していると、その引用はIDだけで届く。カードを選択したら、引用元を再読み込みする経路で開き、スレッドで入れ子の引用を出せるようにする。
    @Test func openingQuotedStatusWithNestedQuoteFetchesItFirst() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let plain = quoting(statuses[0], Quote(state: "accepted", quotedStatus: quoted("q1")))
        let nestedSource = Status(id: "q2", createdAt: Date(timeIntervalSince1970: 0), account: quotedAccount, content: "<p>入れ子</p>", spoilerText: "", url: nil, quote: Quote(state: "accepted", quotedStatusID: "q3"))
        let nested = quoting(statuses[1], Quote(state: "accepted", quotedStatus: nestedSource))
        harness.setStatuses([plain, nested] + statuses.dropFirst(2))
        var openedThreads: [Status.ID] = []
        var fetchedIDs: [Status.ID] = []
        harness.viewController.onOpenThread = { status, _ in openedThreads.append(status.id) }
        harness.viewController.onOpenStatusID = { id, _ in fetchedIDs.append(id) }

        try #require(post(in: harness, of: plain.id)?.embed).sendActions(for: .primaryActionTriggered)
        try #require(post(in: harness, of: nested.id)?.embed).sendActions(for: .primaryActionTriggered)

        #expect(openedThreads == ["q1"])
        #expect(fetchedIDs == ["q2"])
    }

    /// 引用元にだけある絵文字の画像が届いたときも、引用している行を再描画する。
    @Test func emojiDependenciesFollowSharedAuthorUpdates() throws {
        let settings = AppSettings(store: SettingsStore(defaults: TestScratch.defaults("author-emoji")), target: .scope(.app))
        let status = StatusFactory.make(count: 1, startingAt: 1_000)[0]
        let original = status.account
        let emoji = CustomEmoji(shortcode: "new", url: try #require(URL(string: "https://example.com/new.gif")), staticUrl: try #require(URL(string: "https://example.com/new.png")))
        _ = settings.userDisplays.display(of: original, in: settings)
        let updated = Account(id: original.id, username: original.username, acct: original.acct, displayName: ":new:", avatar: nil, emojis: [emoji])
        settings.userDisplays.receive(updated, in: settings)
        let urls = TimelineViewController.emojiURLs(of: status, quoteSources: QuoteSourceChanges(), accountEmojis: { settings.userDisplays.display(of: $0, in: settings).emojis })
        #expect(urls.contains(emoji.url))
        #expect(urls.contains(emoji.staticUrl))
    }

    @Test func emojiURLsIncludeQuotedStatus() throws {
        let emoji = CustomEmoji(shortcode: "q", url: try #require(URL(string: "https://remote.example/q.png")), staticUrl: try #require(URL(string: "https://remote.example/q-static.png")))
        let source = Status(id: "q1", createdAt: Date(timeIntervalSince1970: 0), account: quotedAccount, content: "<p>:q:</p>", spoilerText: "", url: nil, emojis: [emoji])
        let status = quoting(StatusFactory.make(count: 1, startingAt: 1_000)[0], Quote(state: "accepted", quotedStatus: source))

        #expect(TimelineViewController.emojiURLs(of: status, quoteSources: QuoteSourceChanges(), accountEmojis: { $0.emojis }).contains(emoji.staticUrl))
        // 引用元の編集で足された絵文字も含める。
        let added = CustomEmoji(shortcode: "a", url: try #require(URL(string: "https://remote.example/a.png")), staticUrl: try #require(URL(string: "https://remote.example/a-static.png")))
        var changes = QuoteSourceChanges()
        changes.edit(Status(id: "q1", createdAt: source.createdAt, account: quotedAccount, content: "<p>:a:</p>", spoilerText: "", url: nil, emojis: [added], editedAt: Date(timeIntervalSince1970: 10)))
        #expect(TimelineViewController.emojiURLs(of: status, quoteSources: changes, accountEmojis: { $0.emojis }).contains(added.staticUrl))
    }

    /// 承認待ちだった引用を取り直して、承認された引用元のカードに替わるときは、docs/vision.mdの「タイムラインの動き」のとおり伸ばす。
    /// 見えている行は画面上の位置を保ち、下の行は元の位置から新しい位置へ動かす。
    @Test func refreshedQuoteGrowsRowWithMotion() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        var statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let base = statuses[10]
        statuses[10] = quoting(base, Quote(state: "pending"))
        harness.setStatuses(statuses)
        let id = TimelineViewController.ItemID.status(base.id)
        try harness.scroll(to: id, at: .top)
        harness.collectionView.layoutIfNeeded()
        let y = try #require(harness.windowMinY(of: id))
        let height = try #require(harness.visibleCell(of: id)?.frame.height)
        let belowCell = try #require(harness.visibleCell(of: .status(statuses[11].id)))

        statuses[10] = quoting(base, Quote(state: "accepted", quotedStatus: quoted("q1")))
        harness.setStatuses(statuses)

        #expect(configuration(in: harness, of: base.id)?.embed?.text.string == "引用元の本文")
        #expect(try #require(harness.visibleCell(of: id)?.frame.height) > height, "カードに替わって行が伸びていません")
        #expect(harness.windowMinY(of: id) == y)
        #expect(belowCell.layer.animationKeys()?.contains { $0.hasPrefix("rowShift") } == true, "下の行を動かしていません")
    }

    /// 引用元の編集・削除や、読み込み後のアカウントミュートを受け取ると、引用している行のカードを再描画する。
    @Test func sourceChangesRedrawQuotingRows() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let source = quoted("q1")
        let status = quoting(statuses[0], Quote(state: "accepted", quotedStatus: source))
        harness.setStatuses([status] + statuses.dropFirst())
        let vc = harness.viewController
        var changes = QuoteSourceChanges()

        changes.edit(Status(id: "q1", createdAt: source.createdAt, account: quotedAccount, content: "<p>直した本文</p>", spoilerText: "", url: nil, editedAt: Date(timeIntervalSince1970: 10)))
        vc.applyQuoteSourceChanges(changes, affecting: .status("q1"))
        #expect(configuration(in: harness, of: status.id)?.embed?.text.string == "直した本文")

        changes.setAccount(quotedAccount.id, concealedAs: .mutedAccount)
        vc.applyQuoteSourceChanges(changes, affecting: .account(quotedAccount.id))
        #expect(configuration(in: harness, of: status.id)?.embed?.text.string.hasPrefix("ミュートしている人の投稿です") == true)

        changes.delete("q1")
        vc.applyQuoteSourceChanges(changes, affecting: .status("q1"))
        #expect(configuration(in: harness, of: status.id)?.embed?.text.string == "引用元の投稿は削除されました")
        // 引用している投稿は残す。
        #expect(configuration(in: harness, of: status.id)?.body.string == "引用した本文")
    }
}
