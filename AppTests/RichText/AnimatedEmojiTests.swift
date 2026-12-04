import Foundation
import ImageIO
import SciaCore
import SciaTesting
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Scia

/// `LinkLabel`の、アニメーションするカスタム絵文字。
@MainActor
@Suite(.failureState)
struct AnimatedEmojiTests {
    private let font = UIFont.preferredFont(forTextStyle: .body)

    /// 元の画像を`.gif`、静止画を`.png`のURLにした絵文字。
    private func emoji(_ shortcode: String) throws -> CustomEmoji {
        CustomEmoji(
            shortcode: shortcode,
            url: try #require(URL(string: "https://example.social/emoji/\(shortcode).gif")),
            staticUrl: try #require(URL(string: "https://example.social/emoji/\(shortcode).png"))
        )
    }

    /// `frames`フレームの、幅が高さの2倍の画像データ。`type`がGIFならアニメーション画像、PNGで1フレームなら静止画になる。
    /// - Parameter delays: フレームごとの秒数。省くとどのフレームも0.1秒。
    private func imageData(_ type: UTType, frames: Int, delays: [Double]? = nil) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil))
        for index in 0..<frames {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { context in
                UIColor(white: CGFloat(index) / CGFloat(frames), alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
            }
            let delay = delays?[index] ?? 0.1
            let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary
            CGImageDestinationAddImage(destination, try #require(image.cgImage), properties)
        }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// `.gif`のURLには`gifFrames`フレームのGIF、`.png`のURLには静止画を返すストア。
    private func store(gifFrames: Int = 3) throws -> EmojiImageStore<UIImage> {
        let gif = try imageData(.gif, frames: gifFrames)
        let png = try imageData(.png, frames: 1)
        return EmojiImageStore { url in url.pathExtension == "gif" ? gif : png }
    }

    /// 静止画とアニメーション版が届くまで待ってから、`text`を描いたラベル。
    /// - Parameter lineBreakMode: はみ出す分の扱い。本物の本文や名前と同じく、文字列の段落に入れる。UILabelは文字列を入れたときに、
    ///   段落の設定で自分の`lineBreakMode`を上書きするため、ラベルに入れても効かない。
    private func label(
        _ text: RichText, store: EmojiImageStore<UIImage>, settings: AppSettings = AppDependencies.settings,
        numberOfLines: Int = 0, lineBreakMode: NSLineBreakMode = .byWordWrapping, width: CGFloat = 300
    ) async throws -> LinkLabel {
        let renderer = RichTextRenderer(font: font, textColor: .label, settings: settings, emojiImages: store, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: settings.global.emojiStyle)
        let emojis = text.blocks.flatMap(\.inlines).compactMap { inline -> CustomEmoji? in
            if case .emoji(let emoji) = inline { emoji } else { nil }
        }
        // 1回目で読み込みを始め、届くまで待つ。絵文字ごとに画像を描かないと選んだ絵文字も、ほかの場所で読まれたときと同じく両方を読んでおく。
        _ = renderer.render(text)
        for emoji in emojis {
            _ = store.image(for: emoji.staticUrl)
            _ = store.animation(for: emoji.url)
        }
        try await waitUntil { emojis.allSatisfy { store.image(for: $0.staticUrl) != nil && store.hasFinishedLoadingAnimation(for: $0.url) } }
        let label = LinkLabel()
        label.numberOfLines = numberOfLines
        label.emojiImages = store
        let rendered = NSMutableAttributedString(attributedString: renderer.render(text))
        rendered.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: rendered.length)) { value, range, _ in
            let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            style.lineBreakMode = lineBreakMode
            rendered.addAttribute(.paragraphStyle, value: style, range: range)
        }
        label.attributedText = rendered
        let size = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        label.frame = CGRect(origin: .zero, size: CGSize(width: width, height: size.height))
        label.layoutIfNeeded()
        return label
    }

    /// フレームアニメーションを付けたレイヤー。
    private func animatedLayers(of label: LinkLabel) -> [CALayer] {
        (label.layer.sublayers ?? []).filter { $0.animation(forKey: "frames") != nil && !$0.isHidden }
    }

    private func attachment(at index: Int, of label: LinkLabel) -> NSTextAttachment? {
        label.attributedText?.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment
    }

    /// アニメーションする絵文字は、テキスト内では同じサイズの透明な画像で領域だけを確保し、その位置に同じサイズのフレームアニメーション用レイヤーを重ねる。
    @Test func animatedEmojiIsDrawnByLayerOverAttachment() async throws {
        let crab = try emoji("crab")
        let store = try store()
        let label = try await label(RichText.plain("カニ :crab: です", emojis: [crab]), store: store)

        let layers = animatedLayers(of: label)
        #expect(layers.count == 1)
        let index = (label.attributedText?.string as NSString?)?.range(of: "\u{FFFC}").location ?? NSNotFound
        let placeholder = try #require(attachment(at: index, of: label))
        #expect(placeholder.image?.size == CGSize(width: 1, height: 1), "文字の中の画像は透明な場所取りに替える")
        let layer = try #require(layers.first)
        #expect(abs(layer.frame.width - placeholder.bounds.width) < 0.5)
        #expect(abs(layer.frame.height - placeholder.bounds.height) < 0.5)
        #expect(abs(layer.frame.height - font.lineHeight) < 0.5)
        #expect(layer.frame.minX > 0, "前の文字の後ろに置く")
        let animation = try #require(layer.animation(forKey: "frames") as? CAKeyframeAnimation)
        #expect(animation.values?.count == 3)
        #expect(animation.keyTimes?.count == 4)
    }

    /// `crab`の描き方を`display`にした、ログインしているサーバーのアカウントの設定。
    private func settings(_ display: CustomEmojiDisplay, of crab: CustomEmoji) -> AppSettings {
        let settings = AppSettings(defaults: TestScratch.defaults("AnimatedEmojiTests")).forAccount("@alice@example.social")
        settings.setCustomEmojiDisplay(display, of: crab)
        return settings
    }

    /// 「遅く再生」の絵文字は、どのフレームも2倍の長さで再生する。フレームが切り替わるタイミングの割合は変えない。
    @Test(.scratch) func slowEmojiPlaysAtHalfSpeed() async throws {
        let crab = try emoji("crab")
        let label = try await label(RichText.plain(":crab:", emojis: [crab]), store: try store(), settings: settings(.playsSlowly, of: crab))

        let layer = try #require(animatedLayers(of: label).first)
        let animation = try #require(layer.animation(forKey: "frames") as? CAKeyframeAnimation)
        #expect(abs(animation.duration - 0.6) < 0.001)
        #expect(animation.keyTimes?.map(\.doubleValue).last.map { abs($0 - 1) < 0.001 } == true)
    }

    /// 「アニメーションしない」の絵文字は、ほかの場所でアニメーションを読み込んでいてもレイヤーを重ねず、静止画で描画する。
    @Test(.scratch) func stillEmojiIsDrawnWithStaticImage() async throws {
        let crab = try emoji("crab")
        let store = try store()
        let label = try await label(RichText.plain(":crab:", emojis: [crab]), store: store, settings: settings(.still, of: crab))

        #expect(animatedLayers(of: label).isEmpty)
        #expect(attachment(at: 0, of: label)?.image === store.image(for: crab.staticUrl))
    }

    /// 「ショートコードで表示」は画像の代わりに`:shortcode:`を、「表示しない」は何も出さない。ほかのサーバーの同じショートコードの絵文字は変えない。
    @Test(.scratch) func shortcodeAndHiddenEmojisDrawNoImage() throws {
        let crab = try emoji("crab")
        let remote = CustomEmoji(shortcode: crab.shortcode, url: crab.url, staticUrl: crab.staticUrl, domain: "remote.example")
        let text = RichText.plain("A:crab:B", emojis: [crab])
        let remoteText = RichText.plain(":crab:", emojis: [remote])
        for (display, expected) in [(CustomEmojiDisplay.shortcode, "A:crab:B"), (.hidden, "AB")] {
            let renderer = RichTextRenderer(font: font, textColor: .label, settings: settings(display, of: crab), emojiImages: try store(), animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(settings(display, of: crab).global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: settings(display, of: crab).global.emojiStyle)
            #expect(renderer.render(text).string == expected)
            #expect(renderer.render(remoteText).string == "\u{FFFC}")
        }
    }

    /// 「表示しない」にした絵文字の前が空白か段落の先頭なら、後ろの空白を1つ詰め、空白が2つ並んで残らないようにする。
    @Test(.scratch) func hiddenEmojiDoesNotLeaveDoubleSpace() throws {
        let crab = try emoji("crab")
        let renderer = RichTextRenderer(font: font, textColor: .label, settings: settings(.hidden, of: crab), emojiImages: try store(), animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(settings(.hidden, of: crab).global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: settings(.hidden, of: crab).global.emojiStyle)
        for (source, expected) in [("動く :crab: 動く", "動く 動く"), (":crab: :crab: 本文", "本文"), ("前 :crab:", "前 "), ("A:crab: B", "A B")] {
            #expect(renderer.render(RichText.plain(source, emojis: [crab])).string == expected, "\(source)")
        }
        // 書式で区切られて、絵文字の後ろの空白が1文字だけのインラインになっても、詰めるのは1つだけ。
        let split = RichText.html("<p>前 :crab: <b> 本文</b></p>", emojis: [crab])
        #expect(renderer.render(split).string == "前  本文")
    }

    /// セルを再描画して同じ文字列を渡し直しても、レイヤーを作り直さない。作り直すと、再描画するたびにレイヤーとアニメーションを作るコストがかかるため。
    @Test func sameTextKeepsLayers() async throws {
        let crab = try emoji("crab")
        let store = try store()
        let text = RichText.plain("カニ :crab:", emojis: [crab])
        let label = try await label(text, store: store)
        let before = animatedLayers(of: label)
        #expect(before.count == 1)

        label.attributedText = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: store, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle).render(text)
        label.layoutIfNeeded()

        let after = animatedLayers(of: label)
        #expect(after.count == 1)
        #expect(after.first === before.first)
    }

    /// バックグラウンドからフォアグラウンドに戻ったら、同じ文字列でもレイヤーを作り直す。バックグラウンドに移行している間に、レンダーサーバーがアニメーションを外していることがあるため。
    @Test func returningToForegroundRebuildsLayers() async throws {
        let crab = try emoji("crab")
        let label = try await label(RichText.plain("カニ :crab:", emojis: [crab]), store: store())
        let before = animatedLayers(of: label)
        #expect(before.count == 1)

        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        label.layoutIfNeeded()

        let after = animatedLayers(of: label)
        #expect(after.count == 1)
        #expect(after.first !== before.first)
    }

    /// メニューのアニメーションアイコンは、最短フレーム時間を基準の刻みにし、長いフレームはその分だけ繰り返して1周の再生時間を保つ。
    @Test func menuIconKeepsFrameDurations() async throws {
        let animation = try #require(await AnimatedImage.decode(imageData(.gif, frames: 2, delays: [0.1, 0.3]), maxPixelSize: 96))
        let icon = try #require(TimelineViewController.animatedMenuIcon(animation))

        #expect(icon.images?.count == 4)
        #expect(abs(icon.duration - 0.4) < 0.001)
    }

    /// フレーム数が多い絵文字でも、メニューアイコンの画像は300枚以内に収め、1周の再生時間は変えない。
    @Test func menuIconLimitsImagesWithoutSlowingDown() async throws {
        let animation = try #require(await AnimatedImage.decode(imageData(.gif, frames: 400), maxPixelSize: 96))
        let icon = try #require(TimelineViewController.animatedMenuIcon(animation))

        #expect(icon.images?.count == 300)
        #expect(abs(icon.duration - 40) < 0.001)
    }

    /// ティントカラー付きの絵文字（編集履歴で追加した絵文字）は、アニメーションレイヤーの上に、その色のレイヤーを重ねる。
    @Test func tintedEmojiGetsTintLayerOverAnimation() async throws {
        let crab = try emoji("crab")
        let label = try await label(RichText.plain(":crab: :crab:", emojis: [crab]), store: store())
        // 1つ目の絵文字にだけ色を付けた文字列を入れ直す。
        let renderer = RichTextRenderer(font: .preferredFont(forTextStyle: .body), textColor: .label, settings: AppDependencies.settings, emojiImages: try #require(label.emojiImages), animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        let source = NSMutableAttributedString(attributedString: renderer.render(RichText.plain(":crab: :crab:", emojis: [crab])))
        source.addAttribute(.emojiTint, value: UIColor.green, range: (source.string as NSString).range(of: "\u{FFFC}"))
        label.attributedText = source
        label.layoutIfNeeded()

        let layers = animatedLayers(of: label)
        #expect(layers.count == 2)
        #expect(layers.filter { !($0.sublayers ?? []).isEmpty }.count == 1)
        let tinted = try #require(layers.first { !($0.sublayers ?? []).isEmpty })
        let tintLayer = try #require(tinted.sublayers?.first)
        #expect(tintLayer.frame == tinted.bounds, "ティントレイヤーは絵文字のフレームに重ねる")
        #expect(tintLayer.mask?.animation(forKey: "frames") != nil, "色は絵文字と同じフレームアニメーションのマスクで、描画されているピクセルにだけ適用する")
        #expect(tintLayer.mask?.frame == tintLayer.bounds)
    }

    /// 同じ絵文字が続いても、1つずつレイヤーを重ねる。
    @Test func repeatedEmojiGetsLayerEach() async throws {
        let crab = try emoji("crab")
        let label = try await label(RichText.plain(":crab::crab:", emojis: [crab]), store: store())

        let frames = animatedLayers(of: label).map(\.frame).sorted { $0.minX < $1.minX }
        #expect(frames.count == 2)
        #expect(frames.count == 2 && frames[0].maxX <= frames[1].minX + 0.5)
    }

    /// 1フレームしかない画像はアニメーションさせず、テキスト内の静止画のまま描画する。
    @Test func stillEmojiKeepsImageInText() async throws {
        let still = try emoji("still")
        let label = try await label(RichText.plain("a :still: b", emojis: [still]), store: store(gifFrames: 1))

        #expect(animatedLayers(of: label).isEmpty)
        let index = (label.attributedText?.string as NSString?)?.range(of: "\u{FFFC}").location ?? NSNotFound
        #expect(attachment(at: index, of: label)?.image?.size != CGSize(width: 1, height: 1))
    }

    /// 文字列を替えたら、前の絵文字のレイヤーを外す。セルを使い回したときに、前の投稿の絵文字が残らないようにするため。
    @Test func replacingTextRemovesLayers() async throws {
        let crab = try emoji("crab")
        let label = try await label(RichText.plain("カニ :crab:", emojis: [crab]), store: store())
        #expect(animatedLayers(of: label).count == 1)

        label.attributedText = NSAttributedString(string: "絵文字なし")
        label.layoutIfNeeded()

        #expect(animatedLayers(of: label).isEmpty)
    }

    /// 「…」で切られているラベルでも、最後の行の、「…」の幅を足しても行に収まる絵文字は動かす。
    /// 切られて見えない行の絵文字にはレイヤーを置かない。
    @Test func emojiBeforeEllipsisOnLastLineIsAnimated() async throws {
        let crab = try emoji("crab")
        let text = RichText(blocks: [.init(inlines: [.text("上 ", []), .emoji(crab), .lineBreak, .text("下 ", []), .emoji(crab), .lineBreak, .text("隠れる ", []), .emoji(crab)])])
        let label = try await label(text, store: store(), numberOfLines: 2, lineBreakMode: .byTruncatingTail)

        let layers = animatedLayers(of: label)
        #expect(layers.count == 2)
        #expect(layers.allSatisfy { label.bounds.contains($0.frame) })
    }

    /// 「…」で切られているラベルの最後の行で、行末に近く「…」に置き換わるかもしれない絵文字は、動かさず、文字の中の静止画のまま描く。
    @Test func emojiNearEllipsisOnLastLineKeepsStillImage() async throws {
        let crab = try emoji("crab")
        let text = RichText(blocks: [.init(inlines: [.text("上 ", []), .emoji(crab), .lineBreak, .text("下 ", []), .emoji(crab), .lineBreak, .text("隠れる ", []), .emoji(crab)])])
        // 広いラベルで最後の行の絵文字の右端を測り、そこに「…」が入らない幅にする。
        let wide = try await label(text, store: store(), numberOfLines: 2, lineBreakMode: .byTruncatingTail)
        let lastLineEmoji = try #require(animatedLayers(of: wide).max { $0.frame.midY < $1.frame.midY })
        let label = try await label(text, store: store(), numberOfLines: 2, lineBreakMode: .byTruncatingTail, width: lastLineEmoji.frame.maxX + 2)

        let layers = animatedLayers(of: label)
        #expect(layers.count == 1)
        #expect(layers.first.map { $0.frame.midY < label.bounds.midY } == true, "上の行の絵文字だけを動かす")
        let string = label.attributedText?.string as NSString?
        let first = string?.range(of: "\u{FFFC}").location ?? NSNotFound
        let second = string?.range(of: "\u{FFFC}", range: NSRange(location: first + 1, length: (string?.length ?? 0) - first - 1)).location ?? NSNotFound
        #expect(attachment(at: second, of: label)?.image?.size != CGSize(width: 1, height: 1), "最後の行の行末の絵文字は静止画を残す")
    }

    /// 1つの段落が折り返して「…」で切られるときも、最後の行の前のほうの絵文字は、UILabelが描く位置に重ねて動かす。
    /// TextKit 2は「…」で切る段落を折り返さずに1行に並べるため、そのままでは2行目より後の絵文字の位置が取れなかった。
    @Test func emojiOnLastLineOfWrappedTruncatedParagraphIsAnimated() async throws {
        let crab = try emoji("crab")
        let text = RichText.plain("1行目の文章がここにありますので、続けて書いていきます。2行目もまだまだ続いていく長めの文章です。3行目 :crab: そしてまだまだ長い文章が続くので、この行は最後に「…」で切られるはずです。", emojis: [crab])
        let label = try await label(text, store: store(), numberOfLines: 3, lineBreakMode: .byTruncatingTail)

        let layers = animatedLayers(of: label)
        #expect(layers.count == 1)
        #expect(layers.first.map { $0.frame.midY > label.bounds.height * 2 / 3 } == true, "3行目に重ねる")
    }

    /// 画面が左から右でも、右から左に書く段落の最後の行は、「…」が左の端に入るので、絵文字を動かさない。
    @Test func emojiOnLastLineOfRightToLeftParagraphKeepsStillImage() async throws {
        let crab = try emoji("crab")
        let text = RichText.plain("مرحبا :crab: هذا نص طويل جدا يستمر ويستمر حتى يتم قطعه في نهاية السطر الأخير من التسمية", emojis: [crab])
        let label = try await label(text, store: store(), numberOfLines: 1, lineBreakMode: .byTruncatingTail)

        #expect(animatedLayers(of: label).isEmpty)
    }

    /// 「…」で切るラベルでも、切られていなければ、最後の行の絵文字も動かす。
    @Test func lastLineOfUntruncatedLabelIsAnimated() async throws {
        let crab = try emoji("crab")
        let text = RichText(blocks: [.init(inlines: [.text("上 ", []), .emoji(crab), .lineBreak, .text("下 ", []), .emoji(crab)])])
        let label = try await label(text, store: store(), numberOfLines: 2, lineBreakMode: .byTruncatingTail)

        #expect(animatedLayers(of: label).count == 2)
    }

    /// 行末で切ってぼかすラベル（表示名）では、収まっている絵文字は動かし、行末ではみ出す絵文字は静止画のまま描く。
    @Test func clippedEmojiAtLineEndKeepsStillImage() async throws {
        let crab = try emoji("crab")
        let text = RichText.plain("カニ :crab: とても長い名前がここに続いて行末からはみ出す :crab:", emojis: [crab])
        let label = try await label(text, store: store(), numberOfLines: 1, lineBreakMode: .byClipping, width: 120)

        let layers = animatedLayers(of: label)
        #expect(layers.count == 1)
        #expect(layers.allSatisfy { label.bounds.contains($0.frame) })
    }

    /// ストアを渡していないラベルでは、絵文字は静止画のまま描く。
    @Test func labelWithoutStoreKeepsStillImage() async throws {
        let crab = try emoji("crab")
        let store = try store()
        let animated = try await label(RichText.plain(":crab:", emojis: [crab]), store: store)
        #expect(animatedLayers(of: animated).count == 1)

        animated.emojiImages = nil
        animated.attributedText = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: store, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle).render(RichText.plain(":crab:", emojis: [crab]))
        animated.layoutIfNeeded()

        #expect(animatedLayers(of: animated).isEmpty)
    }
}
