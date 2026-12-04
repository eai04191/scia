import Foundation
import SciaCore
import SciaTesting
import Testing
import TextKit2Label
import UIKit
@testable import Scia

/// タイムラインの投稿本文を、バックグラウンドスレッドで事前に生成・レイアウトしておくコンポーネント。
@Suite(.scratch, .failureState)
@MainActor
struct BodyTextPreparerTests {
    private let width: CGFloat = 300
    private let emoji = CustomEmoji(shortcode: "blob", url: URL(string: "https://example.com/blob.gif")!, staticUrl: URL(string: "https://example.com/blob.png")!)

    @Test func timelinePreparesUpcomingBodiesBeforeAndAfterScrolling() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 100, startingAt: 1_000)
        harness.setStatuses(statuses)

        func upcomingBody() throws -> Status {
            let last = try #require(harness.collectionView.indexPathsForVisibleItems.map(\.item).max())
            return statuses[last + 1]
        }
        func expectPrepared(_ status: Status) async throws {
            let controller = harness.viewController
            let builder = controller.postContentBuilder
            let preparer = try #require(builder.preparedBodies)
            let renderer = builder.postBodyRenderer(of: status)
            try await waitUntil {
                preparer.prepared(for: status, translation: nil, renderer: renderer)?.layout != nil
            }
            let prepared = try #require(preparer.prepared(for: status, translation: nil, renderer: renderer))
            #expect(prepared.text.isEqual(to: renderer.render(.status(status))))
        }

        try await expectPrepared(upcomingBody())
        try harness.scroll(to: .status(statuses[60].id), at: .top)
        try await expectPrepared(upcomingBody())
    }

    private func builder(emojiImages: EmojiImageStore<UIImage> = .offline, preparer: BodyTextPreparer? = nil) -> PostContentBuilder {
        PostContentBuilder(tuning: AppDependencies.tuning, renderSettings: PostRenderSettings(settings: AppDependencies.settings), emojiImages: emojiImages, mediaImages: .offline, avatarImages: .offline, preparedBodies: preparer)
    }

    @Test(arguments: [false, true]) func preparesEveryQueuedBodyWithItsOwnText(guessesLinkCardDirections: Bool) async throws {
        let preparer = BodyTextPreparer()
        let builder = builder(preparer: preparer)
        let statuses = StatusFactory.make(count: 12, startingAt: 1_000)
        preparer.prepare(
            statuses,
            renderer: { builder.postBodyRenderer(of: $0, translation: $1) },
            geometry: geometry(of: label()), truncation: { _ in nil },
            translation: { _ in nil }, guessesLinkCardDirections: guessesLinkCardDirections
        )
        try await waitUntil {
            statuses.allSatisfy { preparer.prepared(for: $0, translation: nil, renderer: builder.postBodyRenderer(of: $0)) != nil }
        }
        for status in statuses {
            let renderer = builder.postBodyRenderer(of: status)
            let prepared = try #require(preparer.prepared(for: status, translation: nil, renderer: renderer))
            #expect(prepared.text.isEqual(to: renderer.render(.status(status))))
            #expect(prepared.layout != nil)
        }
    }

    private func status(_ content: String, emojis: [CustomEmoji] = [], language: String = "ja") -> Status {
        Status(
            id: "1",
            createdAt: Date(timeIntervalSince1970: 0),
            account: Account(id: "1", username: "a", acct: "a", displayName: "A", avatar: nil),
            content: content,
            spoilerText: "",
            language: language,
            url: nil,
            emojis: emojis
        )
    }

    private var longContent: String {
        (1...6).map { _ in "<p>\(String(repeating: "長い本文の段落です。禁則処理「かぎかっこ」も入れます。English words too. ", count: 4))</p>" }.joined()
    }

    private func label() -> LinkLabel {
        let label = LinkLabel()
        label.numberOfLines = 0
        label.drawsWithTextKit = true
        label.frame = CGRect(x: 0, y: 0, width: width, height: 1000)
        return label
    }

    private func geometry(of label: EmojiLabel) -> BodyTextPreparer.Geometry {
        BodyTextPreparer.Geometry(style: label.textKitStyle, width: width)
    }

    /// 事前生成をリクエストし、完了するまで待つ。生成中にカスタム絵文字の画像状態が変われば、タイムラインと同様に再リクエストする。
    private func prepare(_ status: Status, builder: PostContentBuilder, preparer: BodyTextPreparer, geometry: BodyTextPreparer.Geometry?, translation: RichText? = nil) async throws -> BodyTextPreparer.Prepared {
        try await waitUntil {
            preparer.prepare([status], renderer: { builder.postBodyRenderer(of: $0, translation: $1) }, geometry: geometry, truncation: { _ in nil }, translation: { _ in translation }, guessesLinkCardDirections: false)
            return preparer.prepared(for: status, translation: translation, renderer: builder.postBodyRenderer(of: status, translation: translation)) != nil
        }
        return try #require(preparer.prepared(for: status, translation: translation, renderer: builder.postBodyRenderer(of: status, translation: translation)))
    }

    /// バックグラウンドで事前生成した本文は、セル構成時にメインスレッドで生成する本文と文字列・属性ともに一致する。
    @Test func preparedTextMatchesMainThread() async throws {
        let preparer = BodyTextPreparer()
        let builder = builder(preparer: preparer)
        let status = status(longContent + "<p>絵文字 :blob: と 😀 と <a href=\"https://example.com\">リンク</a></p>", emojis: [emoji])
        let prepared = try await prepare(status, builder: builder, preparer: preparer, geometry: geometry(of: label()))
        let onMain = builder.body(of: status, base: .cell(), enlargesEmojiOnly: true)

        #expect(EmojiLabel.hasSameContent(prepared.text, onMain))
    }

    /// セル構成時は、事前生成した本文とレイアウトを使用する。ラベルは再レイアウトせずに事前レイアウトで描画し、メインスレッドでレイアウトしたときと同じサイズになる。
    @Test func configurationUsesPreparedLayout() async throws {
        let preparer = BodyTextPreparer()
        let builder = builder(preparer: preparer)
        let status = status(longContent)
        let prepared = try await prepare(status, builder: builder, preparer: preparer, geometry: geometry(of: label()))
        let configuration = builder.configuration(for: status, base: .cell())
        #expect(configuration.body === prepared.text)
        let layout = try #require(configuration.preparedBodyLayout)

        let usingPrepared = label()
        usingPrepared.attributedText = configuration.body
        usingPrepared.usePreparedLayout(layout)
        let onMain = label()
        onMain.attributedText = builder.body(of: status, base: .cell(), enlargesEmojiOnly: true)

        let fitting = CGSize(width: width, height: .greatestFiniteMagnitude)
        #expect(usingPrepared.sizeThatFits(fitting) == onMain.sizeThatFits(fitting))
        #expect(usingPrepared.textKitBaselines(width: width) == onMain.textKitBaselines(width: width))
        let drawn = usingPrepared.textLayout(of: try #require(usingPrepared.attributedText))
        #expect(drawn.layoutManager === layout.entry(width: width, maximumLines: 0)?.layout.layoutManager)
    }

    /// ラベルのスタイルが事前レイアウト時と異なる場合は、事前レイアウトを使わずに再レイアウトする。
    @Test func labelWithDifferentStyleIgnoresPreparedLayout() async throws {
        let preparer = BodyTextPreparer()
        let builder = builder(preparer: preparer)
        let status = status(longContent)
        let prepared = try await prepare(status, builder: builder, preparer: preparer, geometry: geometry(of: label()))
        let other = label()
        other.lineBreakMode = .byCharWrapping
        other.attributedText = prepared.text
        other.usePreparedLayout(prepared.layout)

        #expect(other.preparedLayoutWidth == nil)
    }

    /// 本文のカスタム絵文字の画像状態が生成時点から変化した場合、事前生成済みの本文を無効化し、再リクエスト時に作り直す。
    /// 読み込み中の絵文字はスペースを確保して描画し、失敗した絵文字はショートコード文字列で描画するため。
    @Test func emojiStateChangeInvalidatesPreparedText() async throws {
        let preparer = BodyTextPreparer()
        let gate = Gate()
        let store = EmojiImageStore<UIImage> { _ in
            try await gate.wait()
            throw URLError(.notConnectedToInternet)
        }
        let builder = builder(emojiImages: store, preparer: preparer)
        let status = status("<p>絵文字 :blob:</p>", emojis: [emoji])
        let loading = try await prepare(status, builder: builder, preparer: preparer, geometry: nil)

        gate.open()
        try await waitUntil { store.hasFailed(emoji.staticUrl) }

        #expect(preparer.prepared(for: status, translation: nil, renderer: builder.postBodyRenderer(of: status)) == nil)
        let failed = try await prepare(status, builder: builder, preparer: preparer, geometry: nil)
        #expect(!loading.text.string.contains(":blob:"))
        #expect(failed.text.string.contains(":blob:"))
    }

    /// 本文の絵文字画像を別画面（絵文字ピッカーのプレビューなど）が高解像度で再読み込みしても、前の画像が描画高さに足りていれば事前生成済みの本文をそのまま使う。
    /// 表示が変わらないのに、すでに描画できている本文を作り直さないため。
    @Test func largerReloadByAnotherScreenKeepsPreparedText() async throws {
        let preparer = BodyTextPreparer()
        let png = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return format
        }()).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
        }
        let store = EmojiImageStore<UIImage> { _ in png }
        let builder = builder(emojiImages: store, preparer: preparer)
        let status = status("<p>絵文字 :blob:</p>", emojis: [emoji])
        _ = store.image(for: emoji.staticUrl)
        try await waitUntil { store.image(for: emoji.staticUrl) != nil }
        _ = try await prepare(status, builder: builder, preparer: preparer, geometry: nil)
        let before = try #require(store.image(for: emoji.staticUrl))

        let palette = NSObject()
        store.addListener(owner: palette) { _ in }
        _ = store.image(for: emoji.staticUrl, pixelHeight: 360, requester: palette)
        try await waitUntil { store.image(for: emoji.staticUrl) !== before }

        #expect(preparer.prepared(for: status, translation: nil, renderer: builder.postBodyRenderer(of: status)) != nil)
    }

    /// 訳文を指定して事前生成した本文は訳文用として保持し、原文を描画するときには使わない。
    @Test func preparesTranslatedBody() async throws {
        let preparer = BodyTextPreparer()
        let builder = builder(preparer: preparer)
        let status = status("<p>Hello</p>", emojis: [])
        let translation = RichText(blocks: [RichText.Block(inlines: [.text("こんにちは", [])])])

        let prepared = try await prepare(status, builder: builder, preparer: preparer, geometry: nil, translation: translation)

        #expect(prepared.text.hasTranslationMark)
        #expect(prepared.text.stringWithoutTranslationMark == "こんにちは")
        #expect(preparer.prepared(for: status, translation: nil, renderer: builder.postBodyRenderer(of: status)) == nil)
    }

    /// 訳文は翻訳先の言語の字形で描画し、原文は投稿の言語の字形で描画する。事前生成時も同じ字形にする。
    @Test func translatedBodyUsesGlyphsOfTargetLanguage() async throws {
        let settings = AppSettings(defaults: TestScratch.defaults("BodyTextPreparerTests.glyphs"))
        settings.autoTranslationTarget = "ja"
        let preparer = BodyTextPreparer()
        let builder = PostContentBuilder(tuning: AppDependencies.tuning, renderSettings: PostRenderSettings(settings: settings), emojiImages: .offline, mediaImages: .offline, avatarImages: .offline, preparedBodies: preparer)
        let chinese = status("<p>你好</p>", language: "zh")
        let translation = RichText(blocks: [RichText.Block(inlines: [.text("直す", [])])])
        func language(_ text: NSAttributedString) -> String? {
            text.attribute(.languageIdentifier, at: 0, effectiveRange: nil) as? String
        }

        #expect(language(builder.configuration(for: chinese, base: .cell()).body) == "zh-Hans")
        #expect(language(builder.configuration(for: chinese, translation: translation, base: .cell()).body) == "ja")
        let prepared = try await prepare(chinese, builder: builder, preparer: preparer, geometry: nil, translation: translation)
        #expect(language(prepared.text) == "ja")
    }

    /// 本文の描画設定（フォントサイズや行間など）が生成時点から変わった場合は、事前生成済みの本文を使わない。
    @Test func styleChangeInvalidatesPreparedText() async throws {
        let preparer = BodyTextPreparer()
        let builder = builder(preparer: preparer)
        let status = status(longContent)
        _ = try await prepare(status, builder: builder, preparer: preparer, geometry: nil)
        var renderer = builder.postBodyRenderer(of: status)
        renderer.lineSpacing += 1

        #expect(preparer.prepared(for: status, translation: nil, renderer: renderer) == nil)
    }

    /// 投稿が編集されて本文が変わった場合は、事前生成済みの本文を使わない。
    @Test func editedContentInvalidatesPreparedText() async throws {
        let preparer = BodyTextPreparer()
        let builder = builder(preparer: preparer)
        _ = try await prepare(status(longContent), builder: builder, preparer: preparer, geometry: nil)
        let edited = status("<p>編集した本文</p>")

        #expect(preparer.prepared(for: edited, translation: nil, renderer: builder.postBodyRenderer(of: edited)) == nil)
    }

    /// リンクカード文字列の書字方向も、バックグラウンドスレッドで事前に判定しておく。
    @Test func guessesLinkCardDirectionsAhead() async throws {
        let preparer = BodyTextPreparer()
        let builder = builder(preparer: preparer)
        let title = "مرحبا بكم في موقعنا \(unique(in: "٠١٢٣٤٥٦٧٨٩ابتثجح"))"
        let description = "ようこそ、私たちのサイトへ \(unique(in: "あいうえおかきくけこさしすせそた"))"
        let status = Status(
            id: "1",
            createdAt: Date(timeIntervalSince1970: 0),
            account: Account(id: "1", username: "a", acct: "a", displayName: "A", avatar: nil),
            content: "<p>本文</p>",
            spoilerText: "",
            url: nil,
            card: PreviewCard(url: URL(string: "https://example.com/page")!, title: title, description: description, type: .link, providerName: "")
        )
        preparer.prepare([status], renderer: { builder.postBodyRenderer(of: $0, translation: $1) }, geometry: nil, truncation: { _ in nil }, translation: { _ in nil }, guessesLinkCardDirections: true)

        try await waitUntil { GuessedWritingDirection.isKnown(title) && GuessedWritingDirection.isKnown(description) }
        #expect(GuessedWritingDirection.isRightToLeft(title))
        #expect(!GuessedWritingDirection.isRightToLeft(description))
    }

    /// 判定の結果はテストをまたいでキャッシュするので、ほかのテストで判定済みにならないよう、文字を毎回変える。
    /// UUIDの英数字をそのまま足すと、言語の判定がその英数字に引っぱられ、アラビア語の文がルーマニア語などと判定されることがある。
    /// 16進の各字を、判定したい言語の16字に置き換えて足す。
    private func unique(in digits: String) -> String {
        let digits = Array(digits)
        return String(UUID().uuidString.compactMap { $0.hexDigitValue.map { digits[$0] } })
    }

    /// 長い文字列は先頭のみで判定し、キャッシュ内の他の結果を追い出さない。
    @Test func longTextKeepsOtherGuesses() {
        let short = "こんにちは \(UUID().uuidString)"
        _ = GuessedWritingDirection.isRightToLeft(short)
        let long = String(repeating: "مرحبا بكم في موقعنا ", count: 20_000)

        #expect(GuessedWritingDirection.isRightToLeft(long))
        #expect(GuessedWritingDirection.isKnown(long))
        #expect(GuessedWritingDirection.isKnown(short))
    }

    /// 幅が決まる前のラベルでも、事前レイアウトの幅を使って長い本文を省略するかを判定する。
    /// 幅0のコンテナは幅制限なしでレイアウトするため、1段落の長い本文を1行とみなして省略しないと判定してしまう。
    @Test func truncationBeforeLayoutUsesPreparedWidth() async throws {
        let preparer = BodyTextPreparer()
        let builder = builder(preparer: preparer)
        let status = status("<p>\(String(repeating: "1段落だけの長い本文です。", count: 30))</p>")
        let truncation = try #require(BodyTruncation(threshold: 5, lines: 3))
        let style = label().textKitStyle
        let prepared = try await prepare(status, builder: builder, preparer: preparer, geometry: BodyTextPreparer.Geometry(style: style, width: width))
        let fresh = LinkLabel()
        fresh.numberOfLines = 0
        fresh.drawsWithTextKit = true
        fresh.truncation = truncation
        fresh.attributedText = prepared.text
        let layout = PreparedTextLayout(source: prepared.text, style: style, width: width, truncation: truncation)
        fresh.usePreparedLayout(layout)

        #expect(fresh.bounds.width == 0)
        #expect(fresh.isTruncatedByLength)
    }
}
