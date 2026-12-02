import ImageIO
import SciaCore
import SwiftUI
import Testing
import SciaTesting
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct AppearanceEditorTests {
    private func makeSettings() throws -> AppSettings {
        let defaults = TestScratch.defaults("AppearanceEditorTests")
        return AppSettings(defaults: defaults)
    }

    private let large = UITraitCollection(preferredContentSizeCategory: .large)

    /// 既定の差では、設定を足す前と同じ大きさで描く。本文と時刻と名前はsubheadline、リンクカードのサイト名はcaption1、投票の票数と注意書きのボタンはfootnote。
    @Test func defaultTypographyMatchesPreviousTextStyles() throws {
        let typography = PostTypography(settings: try makeSettings())
        func size(_ style: UIFont.TextStyle) -> CGFloat {
            UIFont.preferredFont(forTextStyle: style, compatibleWith: large).pointSize
        }
        #expect(typography.font(.body, compatibleWith: large).pointSize == size(.subheadline))
        #expect(typography.font(.time, compatibleWith: large).pointSize == size(.subheadline))
        #expect(typography.font(.namePrimary, compatibleWith: large).pointSize == size(.subheadline))
        #expect(typography.font(.linkCardDetail, compatibleWith: large).pointSize == size(.caption1))
        #expect(typography.font(.pollFooter, compatibleWith: large).pointSize == size(.footnote))
        #expect(typography.font(.spoilerButton, compatibleWith: large).pointSize == size(.footnote))
        #expect(typography.font(.namePrimary, compatibleWith: large).fontDescriptor.symbolicTraits.contains(.traitBold))
        // 通知の誰が何をしたかの行は、文字の段で本文の1段上にする。ハンドルとメンションの上の行は本文と同じ。
        #expect(typography.font(.notificationHeader, compatibleWith: large).pointSize == size(.body))
        #expect(typography.font(.notificationAccount, compatibleWith: large).pointSize == size(.subheadline))
        #expect(typography.font(.notificationContext, compatibleWith: large).pointSize == size(.subheadline))
    }

    /// 本文を大きくすると、ほかの文字も本文との差を保って一緒に大きくなる。
    /// 文字サイズが標準でなくても、1pt違えば違う大きさで描く。`UIFontMetrics.scaledFont`は大きさを整数に丸め、小さい文字サイズでは15ptと16ptが同じ14ptになるため。
    @Test(arguments: [UIContentSizeCategory.extraSmall, .small, .medium, .large, .extraLarge, .accessibilityMedium])
    func onePointStepChangesSizeAtEveryCategory(category: UIContentSizeCategory) throws {
        let settings = try makeSettings()
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        var sizes: [CGFloat] = []
        for offset in -2...2 {
            settings.setValue(Double(offset), for: AppearanceTexts.notificationHeader.size)
            sizes.append(PostTypography(settings: settings).font(.notificationHeader, compatibleWith: traits).pointSize)
        }
        #expect(Set(sizes).count == sizes.count, "\(category.rawValue)で、1ptずつ変えた大きさ\(sizes)に同じものがあります")
    }

    /// アクションバーの件数は、時刻の文字を変えても変わらず、件数の文字で変わる。
    @Test func actionBarCountsFollowOnlyTheirOwnText() throws {
        let settings = try makeSettings()
        let before = PostTypography(settings: settings)
        settings.setValue(4, for: AppearanceTexts.time.size)
        settings.setValue(Double(TextWeight.bold.rawValue), for: AppearanceTexts.time.weight)
        let timeChanged = PostTypography(settings: settings)
        #expect(timeChanged.font(.actionBarCounts, compatibleWith: large) == before.font(.actionBarCounts, compatibleWith: large))

        settings.setValue(4, for: AppearanceTexts.actionBarCounts.size)
        #expect(PostTypography(settings: settings).standardPointSize(.actionBarCounts) == before.standardPointSize(.actionBarCounts) + 4)
    }

    @Test func bodyOffsetMovesEveryRole() throws {
        let settings = try makeSettings()
        let before = PostTypography(settings: settings)
        settings.setValue(3, for: AppearanceTexts.body.size)
        let after = PostTypography(settings: settings)
        for role in PostTypography.Role.allCases {
            #expect(after.standardPointSize(role) == before.standardPointSize(role) + 3)
        }
    }

    /// iPhoneの文字サイズを大きくすると、設定の差を付けた文字も大きくなる。
    @Test func typographyFollowsContentSizeCategory() throws {
        let settings = try makeSettings()
        settings.setValue(2, for: AppearanceTexts.name.size)
        let typography = PostTypography(settings: settings)
        let larger = UITraitCollection(preferredContentSizeCategory: .accessibilityLarge)
        #expect(typography.font(.namePrimary, compatibleWith: larger).pointSize > typography.font(.namePrimary, compatibleWith: large).pointSize)
    }

    /// 投稿の組み立ては、設定の文字の大きさで本文を描く。
    @Test func builderUsesBodyText() throws {
        let settings = try makeSettings()
        settings.setValue(4, for: AppearanceTexts.body.size)
        let timeline = TimelineViewController(settings: settings, refresh: {}, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let configuration = timeline.contentConfiguration(for: status, base: .cell())
        let font = try #require(configuration.body.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        #expect(font.pointSize == PostTypography(settings: settings).font(.body).pointSize)
    }

    @Test func verticalGapIsBandBetweenParts() {
        let frames: AppearancePreviewFrames = [
            .nameRow: [CGRect(x: 60, y: 10, width: 300, height: 20)],
            .bodyText: [CGRect(x: 60, y: 35, width: 280, height: 40)],
        ]
        let found = AppearanceHighlight.verticalGap(above: [.nameRow], below: [.spoiler, .bodyText]).locate(in: [frames])
        #expect(found?.row == 0)
        #expect(found?.rects == [CGRect(x: 60, y: 30, width: 300, height: 5)])
    }

    /// 余白が0でも見えるよう、細い帯にする。
    @Test func zeroGapStillShowsThinBand() {
        let frames: AppearancePreviewFrames = [
            .avatar: [CGRect(x: 16, y: 10, width: 40, height: 40)],
            .nameRow: [CGRect(x: 56, y: 10, width: 300, height: 20)],
        ]
        let found = AppearanceHighlight.horizontalGap(leading: [.avatar], trailing: [.nameRow]).locate(in: [frames])
        #expect(found?.rects.first?.width == AppearanceHighlight.minimumGapThickness)
        #expect(found?.rects.first?.midX == 56)
    }

    /// 本文のない投稿だけの余白は、本文のある行では示さず、本文のない行を探す。
    @Test func gapSkipsRowsWithAbsentPart() {
        let withBody: AppearancePreviewFrames = [
            .nameGlyphs: [CGRect(x: 60, y: 10, width: 300, height: 20)],
            .bodyText: [CGRect(x: 60, y: 35, width: 280, height: 40)],
            .media: [CGRect(x: 60, y: 85, width: 280, height: 100)],
        ]
        let mediaOnly: AppearancePreviewFrames = [
            .nameGlyphs: [CGRect(x: 60, y: 10, width: 300, height: 20)],
            .media: [CGRect(x: 60, y: 42, width: 280, height: 100)],
        ]
        let highlight = AppearanceHighlight.verticalGap(above: [.postHeader, .nameGlyphs], below: [.media], absent: [.spoiler, .bodyText])
        let found = highlight.locate(in: [withBody, mediaOnly])
        #expect(found?.row == 1)
        #expect(found?.rects == [CGRect(x: 60, y: 30, width: 300, height: 12)])
    }

    /// プレビューの見本だけで、どの項目も場所を示せる。引用の区画は、いつも見本へ足す引用のカードで示す。
    @Test func samplesShowEveryItem() throws {
        let settings = try makeSettings()
        // アクションバーは、レイアウトに置いたときだけすべての見本に出る。組み込みのレイアウトにない部品「注意書きの文字」も置く。
        settings.postLayout = PostLayout.standard.ensuring(.spoilerText, before: [.spoiler])
        let preview = AppearancePreviewView(frame: CGRect(x: 0, y: 0, width: 402, height: 2_000))
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        preview.apply(samples.configurations(colorScheme: .light, revision: 0))
        preview.layoutIfNeeded()
        // 「全体」の項目には、投稿の外の文字だけに効くもの（カスタム絵文字のアニメーション）があるので、人の行も並べる。
        let rows = preview.rowFrames() + accountRowFrames(samples, elements: [.accountRow])
        for item in AppearanceCatalog.values {
            let highlight = try #require(AppearanceHighlight(item), "\(item.id)に示す場所がありません")
            #expect(highlight.locate(in: rows) != nil, "\(item.id)の場所が見本にありません")
        }
        // 「外観」の「通知」のテキストの選択肢は、通知の見本で確かめる（`NotificationAppearanceEditorTests`）。
        let notificationChoices = Set(NotificationAppearancePage.all.flatMap(\.choices))
        for choice in AppearanceChoice.allCases where !notificationChoices.contains(choice) {
            #expect(AppearanceHighlight(choice)?.locate(in: rows) != nil, "\(choice)の場所が見本にありません")
        }
    }

    /// 部品とグループの画面の見本で、その画面のどの項目も、触っている間は場所を示せる。見本は、既定の選んだ要素に、その画面で足す要素を足したもの。
    @Test(arguments: AppearancePage.all)
    func pageSamplesShowTheirItems(page: AppearancePage) throws {
        let settings = try makeSettings()
        // トップの画面には置いた部品の行だけが並ぶので、部品の画面は、その部品を置いたレイアウトで開く。
        if case .part(let part) = page {
            settings.postLayout = settings.postLayout.ensuring(part, before: [])
        }
        let elements = AppearanceSampleElement.defaultSelection.union(page.sampleElements)
        for item in page.values {
            let highlight = try #require(AppearanceHighlight(item), "\(item.id)に示す場所がありません")
            let rows = layOutSamples(settings, elements: elements, focus: .value(item))
            #expect(highlight.locate(in: rows) != nil, "\(item.id)の場所が\(page.title)の見本にありません")
        }
        for choice in page.choices {
            let rows = layOutSamples(settings, elements: elements, focus: .choice(choice))
            #expect(AppearanceHighlight(choice)?.locate(in: rows) != nil, "\(choice)の場所が\(page.title)の見本にありません")
        }
    }

    /// 「全体」のユーザーの一覧ではアカウントの表示に効く項目の場所を示せる（docs/appearance.mdの「「全体」の画面のプレビュー」）。
    @Test func globalItemsShowInAccountRows() throws {
        let settings = try makeSettings()
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        let rows = accountRowFrames(samples, elements: AppearancePage.global.sampleElements)
        try #require(!rows.isEmpty)
        for item in AppearancePage.global.values {
            #expect(AppearanceHighlight(item)?.locate(in: rows) != nil, "\(item.id)の場所がユーザーの一覧の行にありません")
        }
        for choice in AppearancePage.global.choices where choice != .favouriteSymbol {
            #expect(AppearanceHighlight(choice)?.locate(in: rows) != nil, "\(choice)の場所がユーザーの一覧の行にありません")
        }
    }

    @Test func favouriteIconHighlightsTheActionBar() throws {
        let settings = try makeSettings()
        settings.postLayout = .standard
        let rows = layOutSamples(settings, elements: [.actionBar], focus: .choice(.favouriteSymbol))
        #expect(AppearanceHighlight(AppearanceChoice.favouriteSymbol)?.locate(in: rows) != nil)
    }

    /// 投稿の添付ファイルは本文の下、カードの添付ファイルだけ本文の右に並べるときも、右に並べる写真にだけ効く項目を触っている間は、その場所を示せる。
    @Test func besideItemsShowWhenOnlyEmbedIsBeside() throws {
        let settings = try makeSettings()
        settings.appearance.mediaArrangement = .belowBody
        settings.appearance.embedMediaArrangement = .besideBody
        // 項目の場所は、右に並べた写真がなければ下に並べた写真で示すので、右に並べた写真が見本にあるかを直接確かめる。
        func showsBesideMedia(_ focus: AppearanceFocus) -> Bool {
            layOutSamples(settings, elements: AppearancePage.part(.media).sampleElements, focus: focus).contains { $0[.besideMedia] != nil || $0[.xPostBesideMedia] != nil }
        }
        #expect(showsBesideMedia(.value(AppearanceCatalog.mediaBesideSide)))
        #expect(showsBesideMedia(.choice(.tiltsStackedPhotos)))
    }

    /// 画面で見本に足す要素は、どれも要る。除くと、その画面のどれかの項目の場所を示せなくなる。
    /// 既定の設定のほか、その画面の選ぶ項目を1つずつ変えた設定と、アクションバーを置かないレイアウトでも確かめる。設定によって、その要素でしか出ない部品があるため。
    /// 場所は、項目が効く本来の部品で確かめる（`primary`）。投稿のあいだに出る項目は、隣り合う投稿があるときだけ示せたことにする（`betweenPosts`）。
    @Test(arguments: AppearancePage.all)
    func pageSampleElementsAreAllNeeded(page: AppearancePage) throws {
        let focuses = page.values.map { AppearanceFocus.value($0) } + page.choices.map { AppearanceFocus.choice($0) }
        // 項目のない画面（項目を「外観」の「引用」へ移した「引用」）の要素は、置き方を変えるときに部品を見せるために足す。
        guard !focuses.isEmpty else { return }
        var variants = [AppSettings(defaults: TestScratch.defaults("AppearanceEditorTests-needed"))]
        for choice in page.choices {
            let settings = AppSettings(defaults: TestScratch.defaults("AppearanceEditorTests-needed-\(choice)"))
            _ = AppearanceSheets.change(choice, in: settings)
            variants.append(settings)
        }
        let compact = AppSettings(defaults: TestScratch.defaults("AppearanceEditorTests-needed-compact"))
        compact.postLayout = .compact
        variants.append(compact)
        // 組み込みのレイアウトにない部品の画面は、その部品を置いたレイアウトで開く（`pageSamplesShowTheirItems`）。
        if case .part(let part) = page, !PostLayout.standard.parts.contains(part) {
            for settings in variants {
                settings.postLayout = settings.postLayout.ensuring(part, before: [])
            }
        }
        for element in page.sampleElements.sorted(by: { $0.rawValue < $1.rawValue }) {
            let needed = variants.contains { settings in
                focuses.contains { focus in
                    Self.locates(focus, in: layOutSamples(settings, elements: page.sampleElements, focus: focus))
                        && !Self.locates(focus, in: layOutSamples(settings, elements: page.sampleElements.subtracting([element]), focus: focus))
                }
            }
            #expect(needed, "\(page.title)の画面で足す\(element.title)は、除いてもその画面のすべての項目の場所を示せます")
        }
    }

    /// 項目の場所を、本来の部品で示せるか。
    private static func locates(_ focus: AppearanceFocus, in rows: [AppearancePreviewFrames]) -> Bool {
        if betweenPosts.contains(focus), rows.count < 2 { return false }
        let highlight: AppearanceHighlight? = switch focus {
        case .value(let item): AppearanceHighlight(item)
        case .choice(let choice): AppearanceHighlight(choice)
        }
        return highlight.map { primary($0).locate(in: rows) != nil } ?? false
    }

    /// 項目が効く本来の部品。プレビューでは、本来の部品が見本にないとき（件数を表示しない設定で件数がない、など）に代わりの場所を示すが、その場所には項目が効かないので数えない。
    private static func primary(_ highlight: AppearanceHighlight) -> AppearanceHighlight {
        switch highlight {
        case .firstOf(let candidates): candidates.first.map(primary) ?? highlight
        case .firstPart(let parts): parts.first.map { .part($0) } ?? highlight
        default: highlight
        }
    }

    /// 投稿の中ではなく、上下の投稿とのあいだの見え方を決める項目。投稿が1件だけでは、隣の投稿とどう並ぶかが分からない。
    private static let betweenPosts: Set<AppearanceFocus> = [
        .value(AppearanceCatalog.rowPaddingTop),
        .value(AppearanceCatalog.rowPaddingBottom),
        .choice(.showsSeparators),
    ]

    /// 要素を選んでいなければ、見本は基本の投稿1件だけにする。2件に分かれる要素を選ばない限り、選んだ要素も同じ1件に足す。
    @Test func elementsAreAddedToOneSample() throws {
        let samples = AppearanceSamples(settings: try makeSettings(), tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(samples.configurations(colorScheme: .light, revision: 0, elements: []).count == 1)
        #expect(samples.configurations(colorScheme: .light, revision: 0, elements: [.boost, .media, .linkCard, .poll, .reactions]).count == 1)
        #expect(samples.configurations(colorScheme: .light, revision: 0, elements: [.boost, .reply]).count == 2)
        #expect(samples.configurations(colorScheme: .light, revision: 0, elements: [.nextPosts]).count == 3)
    }

    /// 見本の高さは、高さを合わせ直すきっかけが変わったときに渡し直し、値を変えて高さが変わっても渡さない。
    @Test func fitsHeightOnlyWhenFitRevisionChanges() async throws {
        let settings = try makeSettings()
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        let preview = AppearanceTimelinePreviewController(timeline: samples.timeline)
        preview.view.frame = CGRect(x: 0, y: 0, width: 402, height: 400)
        var heights: [CGFloat] = []
        preview.onFitHeight = { heights.append($0) }
        func apply(fitRevision: Int) {
            preview.apply(entries: samples.entries(colorScheme: .light, elements: [.longBody]), fitRevision: fitRevision)
            preview.view.layoutIfNeeded()
        }
        apply(fitRevision: 0)
        settings.setValue(40, for: AppearanceTexts.body.size)
        apply(fitRevision: 0)
        settings.setValue(20, for: AppearanceTexts.body.size)
        apply(fitRevision: 1)
        // 渡すのは並べ終えたあとなので、2回目が届くまで待つ。値を変えたときに渡していれば、3回渡る。
        try await waitUntil { heights.count >= 2 }
        #expect(heights.count == 2)
        #expect(heights[1] == samples.timeline.collectionView.collectionViewLayout.collectionViewContentSize.height)
    }

    /// レイアウトを置き換えて合わせ直すと、置き換えたレイアウトで並べた高さを渡す。再描画は値が変わったあとで走るので、待たずに測ると前の高さを渡す。
    @Test func fitsHeightOfReplacedLayout() async throws {
        let settings = try makeSettings()
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        let preview = AppearanceTimelinePreviewController(timeline: samples.timeline)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 800)
        window.rootViewController = preview
        window.isHidden = false
        defer { window.isHidden = true }
        var heights: [CGFloat] = []
        preview.onFitHeight = { heights.append($0) }
        func apply(fitRevision: Int) {
            preview.apply(entries: samples.entries(colorScheme: .light, elements: []), fitRevision: fitRevision)
            preview.view.layoutIfNeeded()
        }
        apply(fitRevision: 0)
        try await waitUntil { heights.count >= 1 }
        settings.postLayout = .compact
        apply(fitRevision: 1)
        try await waitUntil { heights.count >= 2 }
        #expect(heights[1] < heights[0])
        #expect(heights[1] == samples.timeline.collectionView.collectionViewLayout.collectionViewContentSize.height)
    }

    /// アクションバーを置かないレイアウトで、見本にアクションバーを足したり外したりすると、同じ見本の投稿も、アクションバーを出し入れして再描画する。
    @Test func togglingActionBarElementRedrawsTheSample() async throws {
        let settings = try makeSettings()
        settings.postLayout = .compact
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        let preview = AppearanceTimelinePreviewController(timeline: samples.timeline)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 2_000)
        window.rootViewController = preview
        window.isHidden = false
        defer { window.isHidden = true }
        func showsActionBar(elements: Set<AppearanceSampleElement>) -> Bool {
            samples.present(samples.presentation(colorScheme: .light, elements: elements))
            preview.apply(entries: samples.entries(colorScheme: .light, elements: elements), fitRevision: 0)
            preview.view.layoutIfNeeded()
            samples.timeline.collectionView.layoutIfNeeded()
            return samples.timeline.collectionView.visibleCells.contains { ($0.contentView as? PostContentView)?.postBody.actionBar != nil }
        }
        #expect(!showsActionBar(elements: [.boost]))
        #expect(showsActionBar(elements: [.boost, .actionBar]))
        #expect(!showsActionBar(elements: [.boost]))
    }

    /// ズームできる見本の地は、並べた投稿の上下で止まる。見本は縮む途中の行を切らないよう枠で切らないので、中身より伸びた地はキャンバスの方眼の上に出る。
    @Test func zoomableSampleBackgroundCoversOnlyRows() throws {
        let samples = AppearanceSamples(settings: try makeSettings(), tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        let preview = ZoomableAppearancePreviewController(timeline: samples.timeline, tuning: TuningStore(defaults: nil), frameSource: ManualFrameSource())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 800)
        window.rootViewController = preview
        window.isHidden = false
        defer { window.isHidden = true }
        preview.apply(entries: samples.entries(colorScheme: .light, elements: [.boost, .nextPosts]), settingsRevision: 0, openKey: 0, sampleKey: nil)
        let collectionView = samples.timeline.collectionView
        preview.view.layoutIfNeeded()
        collectionView.layoutIfNeeded()
        preview.view.layoutIfNeeded()
        let cells = collectionView.visibleCells.filter { !$0.isHidden }
        try #require(cells.count > 1)
        let content = CGRect(origin: .zero, size: collectionView.contentSize).insetBy(dx: -0.5, dy: -0.5)
        for view in collectionView.subviews where !view.isHidden && (view.backgroundColor?.cgColor.alpha ?? 0) > 0 {
            #expect(content.contains(view.frame), "\(type(of: view)) 枠=\(view.frame) 中身=\(collectionView.contentSize)")
        }
        let rows = cells.dropFirst().reduce(cells[0].frame) { $0.union($1.frame) }
        let background = collectionView.convert(preview.sampleBackgroundFrameForTesting, from: samples.timeline.view)
        #expect(abs(background.minY - rows.minY) < 0.5 && abs(background.maxY - rows.maxY) < 0.5, "地=\(background) 行=\(rows)")
    }

    /// 同梱した見本の写真は、どれも読めて、比率の上限を見せる写真は既定の上限を超えている。上限ちょうどでは、値を変えても見本が変わらないため。
    @Test func previewPhotosDecode() throws {
        func size(_ photo: PreviewPhoto) throws -> CGSize {
            let url = try #require(PreviewImages.photoURL(photo), "\(photo)が同梱されていません")
            let image = try #require(PreviewImages.data(for: url).flatMap(UIImage.init(data:)), "\(photo)を読めません")
            return CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        }
        let tall = try size(.tall)
        #expect(tall.width / tall.height < AppearanceCatalog.mediaTallestAspectRatio.defaultValue)
        let wide = try size(.wide)
        #expect(wide.width / wide.height > AppearanceCatalog.mediaWidestAspectRatio.defaultValue)
        _ = try size(.gridFirst)
        _ = try size(.gridSecond)
    }

    /// 2×2に並べたサムネイルでは、横の2つと縦の2つの間隔を示し、斜めの組は示さない。
    @Test func gapsBetweenTiles() {
        let tiles = [
            CGRect(x: 0, y: 0, width: 100, height: 50),
            CGRect(x: 104, y: 0, width: 100, height: 50),
            CGRect(x: 0, y: 54, width: 100, height: 50),
            CGRect(x: 104, y: 54, width: 100, height: 50),
        ]
        let gaps = AppearanceHighlight.gaps(between: tiles)
        #expect(Set(gaps.map { "\($0)" }) == Set([
            CGRect(x: 100, y: 0, width: 4, height: 50),
            CGRect(x: 0, y: 50, width: 100, height: 4),
            CGRect(x: 104, y: 50, width: 100, height: 4),
            CGRect(x: 100, y: 54, width: 4, height: 50),
        ].map { "\($0)" }))
    }

    /// ALTやGIFのバッジは、メディア全体ではなくサムネイルの中のバッジの場所を示し、消しても同じ場所を示す。
    @Test(arguments: [true, false])
    func mediaBadgeSlotStaysWhenHidden(showsBadges: Bool) throws {
        let settings = try makeSettings()
        settings.appearance.showsMediaBadges = showsBadges
        let row = try #require(layOutSamples(settings).first { $0[.mediaBadgeSlot] != nil })
        let badges = try #require(row[.mediaBadgeSlot])
        let media = try #require(row[.media]?.first)
        for badge in badges {
            #expect(badge.width > 0 && badge.height > 0)
            #expect(media.contains(badge))
            #expect(badge.width < media.width && badge.height < media.height)
        }
    }

    /// 見本を並べ直すと、行の名前とアバターを、並べ直した見本の人で描く。
    /// 見本の人は通信で受け取らないので、ユーザーの表示が最初に並べた見本のまま残ると、アニメーション版に替えた見本のアバターが動かない。
    /// 見本は、ハンドルが同じ本物の人の表示（ユーザーの表示の置き場）を読まず、書き換えもしない。
    @Test func previewDrawsReplacedSampleAccounts() throws {
        let settings = try makeSettings()
        settings.animatesAvatars = true
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        let preview = AppearanceTimelinePreviewController(timeline: samples.timeline)
        preview.view.frame = CGRect(x: 0, y: 0, width: 402, height: 400)
        let still = try #require(URL(string: "scia-preview://replaced-still"))
        let animated = try #require(URL(string: "scia-preview://replaced-animated"))
        let before = Account(id: "preview-replaced", username: "replaced", acct: "replaced@example.com", displayName: "前の見本", avatar: still)
        let after = Account(id: "preview-replaced", username: "replaced", acct: "replaced@example.com", displayName: "後の見本", avatar: animated, avatarStatic: still)
        let real = Account(id: "real-replaced", username: "replaced", acct: "replaced@example.com", displayName: "本物", avatar: URL(string: "https://example.com/real.png"))
        #expect(settings.userDisplays.display(of: real, in: settings).name == "本物")
        preview.apply(entries: [.account(before)], fitRevision: 0)
        #expect(samples.timeline.accountConfiguration(for: before, base: .cell()).name.string == "前の見本")
        preview.apply(entries: [.account(after)], fitRevision: 0)
        let configuration = samples.timeline.accountConfiguration(for: after, base: .cell())
        #expect(configuration.avatar.url == animated)
        #expect(configuration.avatar.animates)
        #expect(configuration.name.string == "後の見本")
        let stored = settings.userDisplays.display(of: real, in: settings)
        #expect(stored.name == "本物")
        #expect(stored.avatarStatic == real.avatarStatic)
    }

    /// 見本のアバターと絵文字には、静止画と別に、何コマもあるアニメーション版がある。アニメーションを再生する設定の違いを、プレビューで見せるため。
    /// アニメーション版も、ほかの見本の画像と同じく、通信の層を通さずに読む。
    @Test func samplesHaveAnimatedAvatar() async throws {
        let still = try #require(PreviewImages.avatarURL())
        let animated = try #require(await PreviewImages.animatedAvatarWhenReady())
        #expect(animated != still)
        let data = try await AppDependencies.imageData(from: animated)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetCount(source) > 1)
    }

    /// 光の高さと不透明度は、設定ではHDRのときの値を選び、ライトでHDRを使わずに描くときは、決まった割合で低く薄くする。
    /// 既定では、設定に移す前にチューニングで決めていた値（高さ64ptと38pt、ライトの不透明度0.95と0.3）になる。
    @Test func reactionGlowStyleScalesLightSDR() throws {
        let settings = try makeSettings()
        let tuning = TuningStore(defaults: nil)
        let standard = ReactionGlow.Style(tuning: tuning, glow: PostPartAppearance.ReactionGlow(AppearanceSource(settings: settings)))
        #expect(standard.height == 64)
        #expect(abs(standard.lightSDRHeight - 38) < 0.001)
        #expect(standard.lightHDROpacity == 0.95)
        #expect(abs(standard.lightOpacity - 0.3) < 0.001)
        settings.setValue(100, for: AppearanceCatalog.reactionGlowHeight)
        settings.setValue(0.5, for: AppearanceCatalog.reactionGlowLightOpacity)
        settings.appearance.reactionGlowIcons = .scattered
        settings.appearance.reactionGlowLightFavouriteColor = .yellow
        let changed = ReactionGlow.Style(tuning: tuning, glow: PostPartAppearance.ReactionGlow(AppearanceSource(settings: settings)))
        #expect(changed.height == 100)
        #expect(abs(changed.lightSDRHeight - 100 * 38 / 64) < 0.001)
        #expect(changed.lightHDROpacity == 0.5)
        #expect(abs(changed.lightOpacity - 0.5 * 0.3 / 0.95) < 0.001)
        #expect(changed.iconStyle == .scattered)
        #expect(changed.lightFavouriteIsYellow)
    }

    /// アイコンを出すと、光の項目はアイコンの場所を示す。出さないときは、アイコンが出る光を示す。
    @Test(arguments: [ReactionGlowIcons.none, .atBottom, .scattered])
    func reactionGlowIconItemsShowIcons(icons: ReactionGlowIcons) throws {
        let settings = try makeSettings()
        settings.appearance.reactionGlowIcons = icons
        let rows = layOutSamples(settings)
        let highlight = try #require(AppearanceHighlight(AppearanceCatalog.reactionGlowIconSize))
        let found = try #require(highlight.locate(in: rows))
        let row = rows[found.row]
        let expected = icons == .none ? row[.reactionGlow] : row[.reactionGlowIcons]
        #expect(found.rects == expected)
        #expect((row[.reactionGlowIcons] != nil) == (icons != .none))
    }

    /// 「片方だけのときは全幅を光らせる」は、片方だけをした見本の投稿の光を示す。両方をした投稿では、切り替えても見え方が変わらないため。
    @Test func fillsWidthChoiceShowsGlowOfSingleReaction() throws {
        let rows = layOutSamples(try makeSettings())
        let found = try #require(AppearanceHighlight(AppearanceChoice.reactionGlowFillsWidthWhenAlone)?.locate(in: rows))
        #expect(rows[found.row][.reactionGlowAlone] != nil)
    }

    /// 光の高さを0にしても、光があった下の端を示す。高さを変えている最中に、示す場所が消えないようにするため。
    @Test func zeroGlowHeightStillShowsPlace() throws {
        let settings = try makeSettings()
        settings.setValue(0, for: AppearanceCatalog.reactionGlowHeight)
        let highlight = try #require(AppearanceHighlight(AppearanceCatalog.reactionGlowHeight))
        #expect(highlight.locate(in: layOutSamples(settings)) != nil)
    }

    /// アイコンを大きくして散らしても、アイコンは消えない。不透明度は、下の余白に収めて縮めたあとの大きさで、光源からの遠さを測って決めるため。
    @Test func largeScatteredIconsStayVisible() throws {
        let settings = try makeSettings()
        settings.appearance.reactionGlowIcons = .scattered
        settings.setValue(200, for: AppearanceCatalog.reactionGlowIconSize)
        let row = try #require(layOutSamples(settings).first { $0[.reactionGlow] != nil })
        #expect(row[.reactionGlowIcons] != nil)
    }

    /// 光っている投稿にも、タイムラインと同じく区切り線を引くので、区切り線の場所も示す。
    @Test func litRowHasSeparator() throws {
        let rows = layOutSamples(try makeSettings())
        let lit = try #require(rows.first { $0[.reactionGlow] != nil })
        #expect(lit[.separatorLine] != nil)
        #expect(AppearanceHighlight(AppearanceChoice.showsSeparators)?.locate(in: rows) != nil)
    }

    /// ダークモードかライトモードの片方にしか効かない項目を触っている間は、プレビューをそのモードで描く。ほかの項目では、端末のモードのまま描く。
    @Test func appearanceSpecificItemsSwitchPreviewScheme() {
        #expect(AppearanceFocus.value(AppearanceCatalog.reactionGlowDarkOpacity).colorScheme == .dark)
        #expect(AppearanceFocus.value(AppearanceCatalog.reactionGlowLightOpacity).colorScheme == .light)
        #expect(AppearanceFocus.choice(.reactionGlowLightFavouriteColor).colorScheme == .light)
        #expect(AppearanceFocus.value(AppearanceCatalog.reactionGlowHeight).colorScheme == nil)
        #expect(AppearanceFocus.choice(.drawsReactionGlowInHDR).colorScheme == nil)
    }

    /// 既定値と範囲の両端で、見本の投稿を並べて落ちず、行の高さが有限になる。投稿は起動してすぐ描くため、ある値で落ちると、起動するたびに落ちて設定まで戻れない。
    /// 高さはタイムラインのセルと同じく、大きな高さを目安に、高さを譲れる優先度で測る。高さの決まらない制約があると、目安の高さまで伸びる。
    /// - Parameter extreme: 全項目を最小にするならfalse、最大にするならtrue、既定値のままならnil。
    @Test(arguments: [nil, false, true] as [Bool?])
    func extremesLayOutWithFiniteHeights(extreme: Bool?) throws {
        let settings = try makeSettings()
        if let atMaximum = extreme {
            for item in AppearanceCatalog.values {
                settings.setValue(atMaximum ? item.range.upperBound : item.range.lowerBound, for: item)
            }
        }
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        let configurations = samples.configurations(colorScheme: .light, revision: 0)
        for (index, configuration) in configurations.enumerated() {
            let view = PostContentView(configuration: configuration)
            let height = view.systemLayoutSizeFitting(
                CGSize(width: 402, height: CGFloat.greatestFiniteMagnitude),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
            #expect(height.isFinite && height > 0 && height < 100_000, "見本の\(index)番目の高さが\(height)になりました")
        }
        // どの項目の場所を探しても、落ちない。
        let preview = AppearancePreviewView(frame: CGRect(x: 0, y: 0, width: 402, height: 400))
        preview.apply(configurations)
        preview.layoutIfNeeded()
        let rows = preview.rowFrames()
        for item in AppearanceCatalog.values {
            _ = AppearanceHighlight(item)?.locate(in: rows)
        }
    }

    /// 間隔を示す帯の太さは、その項目の値と同じになる。帯がラベルの枠から測られていると、文字の上下の余白の分だけずれる。
    /// 名前と時刻の最小の間隔は、名前が時刻に詰まった投稿で測る。
    @Test(arguments: AppearanceCatalog.values.filter { $0.unit == .point })
    func gapBandMatchesValue(item: AppearanceValue) throws {
        // 強調表示の場所は描画が読んだところから求めるので、メインアクターで求めてから、間隔を示す項目に絞る。
        guard AppearanceHighlight(item)?.measuresGap == true else { return }
        let settings = try makeSettings()
        // 名前の後ろに添える部分がないと、その間隔を示せないため、投稿のコンテキストにもハンドルを出す。
        settings.appearance.contextNameStyle = .nameAndAcct
        let value = item.defaultValue + 3
        settings.setValue(value, for: item)
        let preview = AppearancePreviewView(frame: CGRect(x: 0, y: 0, width: 402, height: 4_000))
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        preview.apply(samples.configurations(colorScheme: .light, revision: 0))
        preview.layoutIfNeeded()
        let found = try #require(AppearanceHighlight(item)?.locate(in: preview.rowFrames()), "\(item.id)の場所が見本にありません")
        for rect in found.rects {
            let thickness = min(rect.width, rect.height)
            #expect(abs(thickness - value) <= 1, "\(item.id)の帯の太さが\(thickness)で、値の\(value)と違います")
        }
    }

    /// カードの区画は「引用」の区画で、見本のカードも引用だけにする。Xの投稿は設定でオンにしたときだけ出すため、見本に出さない。
    @Test func embedSamplesAreQuotesOnly() throws {
        // Xの投稿を展開するようにしていても、見本には出さない。
        let settings = try makeSettings()
        settings.expandsXPosts = true
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        let configurations = samples.configurations(colorScheme: .light, revision: 0)

        #expect(configurations.contains { $0.embed?.id.hasPrefix("quote:") == true })
        #expect(!configurations.contains { $0.embed?.id.hasPrefix("x:") == true })
    }

    /// 見本の行を幅402で並べ、行ごとの部品の枠を返す。
    private func layOutSamples(_ settings: AppSettings, elements: Set<AppearanceSampleElement>? = nil, focus: AppearanceFocus? = nil) -> [AppearancePreviewFrames] {
        let preview = AppearancePreviewView(frame: CGRect(x: 0, y: 0, width: 402, height: 6_000))
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        preview.apply(samples.configurations(colorScheme: .light, revision: 0, elements: elements, focus: focus))
        preview.layoutIfNeeded()
        return preview.rowFrames() + accountRowFrames(samples, elements: elements)
    }

    /// 見本に並べる人の行（`AppearanceSampleElement.accountRow`）の、部品の場所。
    private func accountRowFrames(_ samples: AppearanceSamples, elements: Set<AppearanceSampleElement>?) -> [AppearancePreviewFrames] {
        samples.entries(colorScheme: .light, elements: elements).compactMap { entry in
            guard case .account(let account) = entry else { return nil }
            let view = samples.timeline.accountConfiguration(for: account, base: .cell()).makeContentView()
            let size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            view.frame = CGRect(origin: .zero, size: size)
            view.layoutIfNeeded()
            return (view as? AccountRowView)?.previewFrames()
        }
    }

    /// 投稿のコンテキストのアバターを文字より大きくしても、投稿のコンテキストがアバターの高さまで広がり、名前の行に重ならない。
    @Test func largeContextAvatarDoesNotOverlapNameRow() throws {
        let settings = try makeSettings()
        settings.setValue(60, for: AppearanceCatalog.contextAvatarSize)
        let row = try #require(layOutSamples(settings).first { $0[.contextAvatar] != nil })
        let avatar = try #require(row[.contextAvatar]?.first)
        let name = try #require(row[.nameRow]?.first)
        #expect(avatar.minY >= 0)
        #expect(avatar.maxY <= name.minY + 0.5)
    }

    /// 名前の後ろに添える部分を名前より大きくしても、本文はその文字の字面の下から始まる。
    @Test func largeSecondaryNameDoesNotOverlapBody() throws {
        let settings = try makeSettings()
        settings.setValue(30, for: AppearanceTexts.handle.size)
        let row = try #require(layOutSamples(settings).first { $0[.nameSecondary] != nil && $0[.bodyGlyphs] != nil })
        let secondary = try #require(row[.nameSecondary]?.first)
        let body = try #require(row[.bodyGlyphs]?.first)
        // ラベルの枠は行の高さ分あるので、字面の下端（枠の下端より上）より下から本文が始まれば重ならない。枠の下端との差は数pt。
        #expect(body.minY >= secondary.maxY - 6)
    }
}

private extension AppearanceHighlight {
    /// 間隔を示すか。部品そのものを示すものは、太さが値と一致しないので除く。
    var measuresGap: Bool {
        switch self {
        case .verticalGap, .horizontalGap: true
        case .part(let part): [.mediaTileGaps, .pollOptionGaps, .cardLineGaps, .bodyLineGaps, .bodyParagraphGaps, .visibilitySymbolGap, .editedMarkGap, .nameTimeMinGap].contains(part)
        case .firstOf(let candidates): candidates.first?.measuresGap ?? false
        case .firstPart, .union: false
        }
    }
}

