import SciaCore
import Testing
import SciaTesting
import TextKit2Label
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct LinkCardViewTests {
    private func layout(descriptionLines: Int, showsSite: Bool = true) throws -> (view: LinkCardView, frames: AppearancePreviewFrames) {
        let url = try #require(URL(string: "https://example.com/article"))
        let card = PreviewCard(
            url: url,
            title: "記事のタイトル",
            description: "ストリーミングAPIに対応した、手触りの良いiOS向けMastodonクライアント。日本語と英字が混ざった長い説明",
            type: .link,
            providerName: "Example",
            image: nil
        )
        let view = LinkCardView(store: .offline)
        view.apply(LinkCardView.Content(
            card: .card(card),
            padding: 10,
            transitionDuration: 0,
            thumbnailSide: .left,
            typography: .standard, titleText: AppearanceSource.defaults().text(AppearanceTexts.linkCardTitle), detailText: AppearanceSource.defaults().text(AppearanceTexts.linkCardDetail),
            showsSite: showsSite,
            descriptionLines: descriptionLines,
            lineSpacing: 2
        ))
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 328, height: 400))
        container.addSubview(view)
        view.frame = CGRect(origin: .zero, size: CGSize(width: 328, height: view.intrinsicContentSize.height))
        view.layoutIfNeeded()
        return (view, view.textPreviewFrames(in: view))
    }

    /// タイトルの絵文字倍率を上げると、カードはその分だけ高さが増し、拡大された絵文字の行がサイト名や説明の行に重ならない。
    @Test func scaledTitleEmojisDoNotOverlapOtherRows() throws {
        let url = try #require(URL(string: "https://example.com/article"))
        let card = PreviewCard(url: url, title: "記事😀のタイトル", description: "説明😀", type: .link, providerName: "Example😀", image: nil)
        func laidOut(scale: Double) throws -> LinkCardView {
            let settings = AppSettings.isolated()
            settings.setValue(scale, for: try #require(AppearanceTexts.linkCardTitle.emojiScale))
            let view = LinkCardView(store: .offline)
            view.apply(LinkCardView.Content(card: .card(card), padding: 10, transitionDuration: 0, thumbnailSide: .left, typography: PostTypography(settings: settings), titleText: AppearanceSource.defaults().text(AppearanceTexts.linkCardTitle), detailText: AppearanceSource.defaults().text(AppearanceTexts.linkCardDetail), lineSpacing: 2))
            view.frame = CGRect(origin: .zero, size: CGSize(width: 328, height: view.intrinsicContentSize.height))
            view.layoutIfNeeded()
            return view
        }
        let plain = try laidOut(scale: 1)
        let scaled = try laidOut(scale: 3)
        #expect(scaled.intrinsicContentSize.height > plain.intrinsicContentSize.height)
        // 行の並び（サイト名、タイトル、説明）。ラベルのフレームはフォントの上下余白を含むため、描画される絵文字と字面で比較する。
        let rows = scaled.subviews.compactMap { $0 as? TextKitLabel }.filter { !$0.isHidden }.sorted { $0.frame.minY < $1.frame.minY }
        try #require(rows.count == 3)
        let (site, title, description) = (rows[0], rows[1], rows[2])
        let titleFont = try #require(title.font)
        let titleBaseline = title.frame.minY + title.textKitBaselines(width: title.bounds.width).first
        // 絵文字は描画される絵文字の縦方向の中心を字面の中心に揃える（docs/appearance.mdの「絵文字の大きさ」）。
        let emojiCenter = titleBaseline - RichTextRenderer.emojiCenterHeight * titleFont.pointSize
        let emojiHalf = EmojiFont.glyphHeight(of: titleFont) * 3 / 2
        let siteBottom = site.frame.minY + site.textKitBaselines(width: site.bounds.width).first + (site.font?.pointSize ?? 0) * GlyphMetrics.emBoxDescent
        let descriptionTop = description.frame.minY + description.textKitBaselines(width: description.bounds.width).first - (description.font?.pointSize ?? 0) * GlyphMetrics.emBoxAscent
        #expect(emojiCenter - emojiHalf >= siteBottom - 0.5, "絵文字の上端=\(emojiCenter - emojiHalf) サイト名の字面の下端=\(siteBottom)")
        #expect(emojiCenter + emojiHalf <= descriptionTop + 0.5, "絵文字の下端=\(emojiCenter + emojiHalf) 説明の字面の上端=\(descriptionTop)")
    }

    /// 説明を2行設定にすると、長い説明は2行で描画され、1行のときより高さが増す。
    @Test func descriptionUsesConfiguredLines() throws {
        let one = try layout(descriptionLines: 1)
        let two = try layout(descriptionLines: 2)
        let lineHeight = PostTypography.standard.font(.linkCardDetail).lineHeight
        let description = try #require(two.frames[.cardDescription]?.first)
        #expect(description.height > lineHeight * 1.5)
        // フレームの高さが足りないと、UILabelは収まる行だけを描画する。日本語のフォールバック書体は行が高いため、2行目がフレームに収まっていることを確認する。
        let label = try #require(two.view.descriptionLabelForTesting)
        #expect(linesFitting(in: label) == 2)
        #expect(two.view.intrinsicContentSize.height > one.view.intrinsicContentSize.height)
    }

    /// 説明を0行にしてサイト名も非表示にすると高さが低くなり、説明のプレビューフレームもなくなる。
    @Test func hidesDescriptionAndSite() throws {
        let full = try layout(descriptionLines: 1)
        let compact = try layout(descriptionLines: 0, showsSite: false)
        #expect(compact.frames[.cardDescription] == nil)
        #expect(compact.view.intrinsicContentSize.height < full.view.intrinsicContentSize.height)
    }

    /// 画像の読み込み完了前（blurhashによるぼかし表示中）でも、添付ファイルと同様に画像を選択するとビューアで開き、閉じるときはそのサムネイルへ戻る。
    @Test func opensImageBeforeLoading() throws {
        let url = try #require(URL(string: "https://example.com/article"))
        let image = try #require(URL(string: "https://example.com/image.png"))
        let card = PreviewCard(
            url: url,
            title: "記事のタイトル",
            description: "説明",
            type: .link,
            providerName: "Example",
            image: image,
            width: 400,
            height: 225,
            blurhash: "UcQmF#ay~qofj[WBj[j[~qof9Fayofj[WBj["
        )
        let view = LinkCardView(store: .offline)
        var opened: LinkCardThumbnailView?
        view.onOpenImage = { opened = $0 }
        view.apply(LinkCardView.Content(
            card: .card(card),
            padding: 10,
            transitionDuration: 0,
            thumbnailSide: .left,
            typography: .standard, titleText: AppearanceSource.defaults().text(AppearanceTexts.linkCardTitle), detailText: AppearanceSource.defaults().text(AppearanceTexts.linkCardDetail),
            showsSite: true,
            descriptionLines: 1,
            lineSpacing: 2
        ))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 328, height: 400)
        window.addSubview(view)
        window.isHidden = false
        defer { window.isHidden = true }
        view.frame = CGRect(origin: .zero, size: CGSize(width: 328, height: view.intrinsicContentSize.height))
        view.layoutIfNeeded()

        let open = try #require(view.accessibilityCustomActions?.first { $0.name == "画像を開く" })
        _ = open.actionHandler?(open)

        let thumbnail = try #require(opened)
        #expect(thumbnail.loadedThumbnail == nil)
        #expect(thumbnail.isShowing(image))
    }

    /// ラベルのフレームの高さに収まる行数。UILabelと同様に、収まらない行は数えない。
    private func linesFitting(in label: UILabel) -> Int {
        let storage = NSTextStorage(string: label.text ?? "", attributes: [.font: label.font as Any])
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: label.bounds.size)
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = label.numberOfLines
        manager.addTextContainer(container)
        var count = 0
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, _, _, _, _ in count += 1 }
        return count
    }
}
