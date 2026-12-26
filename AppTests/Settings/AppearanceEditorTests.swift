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

    /// デフォルトのサイズ差では、設定追加前と同じサイズで描画する。本文と時刻と名前はsubheadline、リンクカードのサイト名はcaption1、投票の票数と注意書きボタンはfootnote。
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
        // 通知のアクション行（誰が何をしたかの行）は、フォントサイズの段階で本文より1段上にする。ハンドルとメンションの上の行は本文と同じ。
        #expect(typography.font(.notificationHeader, compatibleWith: large).pointSize == size(.body))
        #expect(typography.font(.notificationAccount, compatibleWith: large).pointSize == size(.subheadline))
        #expect(typography.font(.notificationContext, compatibleWith: large).pointSize == size(.subheadline))
    }

    /// 本文を大きくすると、ほかの文字も本文との差を保って一緒に大きくなる。
    /// 文字サイズが標準でなくても、1pt違えば違うサイズで描画する。`UIFontMetrics.scaledFont`はサイズを整数に丸め、小さい文字サイズでは15ptと16ptが同じ14ptになるため。
    @Test(arguments: [UIContentSizeCategory.extraSmall, .small, .medium, .large, .extraLarge, .accessibilityMedium])
    func onePointStepChangesSizeAtEveryCategory(category: UIContentSizeCategory) throws {
        let settings = try makeSettings()
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        var sizes: [CGFloat] = []
        for offset in -2...2 {
            settings.setValue(Double(offset), for: AppearanceTexts.notificationHeader.size)
            sizes.append(PostTypography(settings: settings).font(.notificationHeader, compatibleWith: traits).pointSize)
        }
        #expect(Set(sizes).count == sizes.count, "\(category.rawValue)で、1ptずつ変えたサイズ\(sizes)に同じものがあります")
    }

    /// アクションバーの件数は、時刻の文字設定を変えても変わらず、件数の文字設定で変わる。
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

    /// Dynamic Typeの文字サイズを大きくすると、サイズ差を設定した文字も大きくなる。
    @Test func typographyFollowsContentSizeCategory() throws {
        let settings = try makeSettings()
        settings.setValue(2, for: AppearanceTexts.name.size)
        let typography = PostTypography(settings: settings)
        let larger = UITraitCollection(preferredContentSizeCategory: .accessibilityLarge)
        #expect(typography.font(.namePrimary, compatibleWith: larger).pointSize > typography.font(.namePrimary, compatibleWith: large).pointSize)
    }

    /// 投稿ビルダーは、設定されたフォントサイズで本文を描画する。
    @Test func builderUsesBodyText() throws {
        let settings = try makeSettings()
        settings.setValue(4, for: AppearanceTexts.body.size)
        let timeline = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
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

    /// 余白が0でも視認できるよう、細いバーにする。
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

    /// プレビューのサンプルだけで、どの項目もハイライト位置を示せる。引用セクションは、常にサンプルへ追加する引用カードで示す。
    @Test func samplesShowEveryItem() throws {
        let settings = try makeSettings()
        // アクションバーは、レイアウトに置いたときだけすべてのサンプルに出る。組み込みのレイアウトにないパーツ「注意書きの文字」も置く。
        settings.postLayout = PostLayout.standard.ensuring(.spoilerText, before: [.spoiler])
        let preview = AppearancePreviewView(frame: CGRect(x: 0, y: 0, width: 402, height: 2_000))
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        preview.apply(samples.configurations(colorScheme: .light, revision: 0))
        preview.layoutIfNeeded()
        // 「全体」の項目には投稿外のテキストのみに効くもの（カスタム絵文字のアニメーション）があるため、アカウント行も並べる。
        let rows = preview.rowFrames() + accountRowFrames(samples, elements: [.accountRow])
        for item in AppearanceCatalog.values {
            let highlight = try #require(AppearanceHighlight(item), "\(item.id)に示す場所がありません")
            #expect(highlight.locate(in: rows) != nil, "\(item.id)のハイライト位置がサンプルにありません")
        }
        // 「外観」の「通知」のテキストの選択肢は、通知のサンプルで確認する（`NotificationAppearanceEditorTests`）。
        let notificationChoices = Set(NotificationAppearancePage.all.flatMap(\.choices))
        for choice in AppearanceChoice.allCases where !notificationChoices.contains(choice) {
            #expect(AppearanceHighlight(choice)?.locate(in: rows) != nil, "\(choice)のハイライト位置がサンプルにありません")
        }
    }

    /// パーツとグループの画面のサンプルで、その画面のどの項目も、操作中はハイライト位置を示せる。サンプルは、デフォルトで選択された要素に、その画面用の要素を追加したもの。
    @Test(arguments: AppearancePage.all)
    func pageSamplesShowTheirItems(page: AppearancePage) throws {
        let settings = try makeSettings()
        // トップ画面には配置したパーツの行だけが並ぶため、パーツの画面は、そのパーツを配置したレイアウトで開く。
        if case .part(let part) = page {
            settings.postLayout = settings.postLayout.ensuring(part, before: [])
        }
        let elements = AppearanceSampleElement.defaultSelection.union(page.sampleElements)
        for item in page.values {
            let highlight = try #require(AppearanceHighlight(item), "\(item.id)に示す場所がありません")
            let rows = layOutSamples(settings, elements: elements, focus: .value(item))
            #expect(highlight.locate(in: rows) != nil, "\(item.id)のハイライト位置が\(page.title)のサンプルにありません")
        }
        for choice in page.choices {
            let rows = layOutSamples(settings, elements: elements, focus: .choice(choice))
            #expect(AppearanceHighlight(choice)?.locate(in: rows) != nil, "\(choice)のハイライト位置が\(page.title)のサンプルにありません")
        }
    }

    /// 「全体」のユーザー一覧ではアカウント表示に効く項目の位置を示せる（docs/appearance.mdの「「全体」の画面のプレビュー」）。
    @Test func globalItemsShowInAccountRows() throws {
        let settings = try makeSettings()
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        let rows = accountRowFrames(samples, elements: AppearancePage.global.sampleElements)
        try #require(!rows.isEmpty)
        for item in AppearancePage.global.values {
            #expect(AppearanceHighlight(item)?.locate(in: rows) != nil, "\(item.id)のハイライト位置がユーザー一覧の行にありません")
        }
        for choice in AppearancePage.global.choices where choice != .favouriteSymbol {
            #expect(AppearanceHighlight(choice)?.locate(in: rows) != nil, "\(choice)のハイライト位置がユーザー一覧の行にありません")
        }
    }

    @Test func favouriteIconHighlightsTheActionBar() throws {
        let settings = try makeSettings()
        settings.postLayout = .standard
        let rows = layOutSamples(settings, elements: [.actionBar], focus: .choice(.favouriteSymbol))
        #expect(AppearanceHighlight(AppearanceChoice.favouriteSymbol)?.locate(in: rows) != nil)
    }

    /// 投稿の添付ファイルは本文の下、カードの添付ファイルだけ本文の右に並べるときも、右に並べる写真にだけ効く項目を操作中は、そのハイライト位置を示せる。
    @Test func besideItemsShowWhenOnlyEmbedIsBeside() throws {
        let settings = try makeSettings()
        settings.appearance.mediaArrangement = .belowBody
        settings.appearance.embedMediaArrangement = .besideBody
        // 項目のハイライト位置は、右に並べた写真がなければ下に並べた写真で示すため、右に並べた写真がサンプルにあるかを直接確認する。
        func showsBesideMedia(_ focus: AppearanceFocus) -> Bool {
            layOutSamples(settings, elements: AppearancePage.part(.media).sampleElements, focus: focus).contains { $0[.besideMedia] != nil || $0[.xPostBesideMedia] != nil }
        }
        #expect(showsBesideMedia(.value(AppearanceCatalog.mediaBesideSide)))
        #expect(showsBesideMedia(.choice(.tiltsStackedPhotos)))
    }

    /// 画面でサンプルに追加する要素はすべて必要で、1つでも除くとその画面のいずれかの項目のハイライト位置を示せなくなる。
    /// デフォルト設定のほか、その画面の選択肢を1つずつ変更した設定と、アクションバーを配置しないレイアウトでも検証する。設定によってその要素でしか表示されないコンポーネントがあるため。
    /// ハイライト位置は項目が効く本来のコンポーネントで判定する（`primary`）。投稿間に出る項目は、隣接する投稿があるときのみ判定対象とする（`betweenPosts`）。
    @Test(arguments: AppearancePage.all)
    func pageSampleElementsAreAllNeeded(page: AppearancePage) throws {
        let focuses = page.values.map { AppearanceFocus.value($0) } + page.choices.map { AppearanceFocus.choice($0) }
        // 項目のない画面（項目を「外観」の「引用」へ移した「引用」）の要素は、配置を変更するときにコンポーネントを表示するために追加する。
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
        // 組み込みのレイアウトにないパーツの画面は、そのパーツを配置したレイアウトで開く（`pageSamplesShowTheirItems`）。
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
            #expect(needed, "\(page.title)の画面で追加する\(element.title)は、除いてもその画面のすべての項目のハイライト位置を示せます")
        }
    }

    /// 項目のハイライト位置を、本来のコンポーネントで示せるか。
    private static func locates(_ focus: AppearanceFocus, in rows: [AppearancePreviewFrames]) -> Bool {
        if betweenPosts.contains(focus), rows.count < 2 { return false }
        let highlight: AppearanceHighlight? = switch focus {
        case .value(let item): AppearanceHighlight(item)
        case .choice(let choice): AppearanceHighlight(choice)
        }
        return highlight.map { primary($0).locate(in: rows) != nil } ?? false
    }

    /// 項目が効く本来のコンポーネント。プレビューでは本来のコンポーネントがサンプルにないとき（件数非表示の設定など）に代替位置を示すが、その位置には項目が効かないため除外する。
    private static func primary(_ highlight: AppearanceHighlight) -> AppearanceHighlight {
        switch highlight {
        case .firstOf(let candidates): candidates.first.map(primary) ?? highlight
        case .firstPart(let parts): parts.first.map { .part($0) } ?? highlight
        default: highlight
        }
    }

    /// 投稿の内部ではなく、上下の投稿とのあいだのレイアウトを決める項目。投稿が1件だけでは、隣接する投稿との関係が分からない。
    private static let betweenPosts: Set<AppearanceFocus> = [
        .value(AppearanceCatalog.rowPaddingTop),
        .value(AppearanceCatalog.rowPaddingBottom),
        .choice(.showsSeparators),
    ]

    /// 要素を選んでいなければ、サンプルは基本の投稿1件だけにする。2件に分かれる要素を選ばない限り、選んだ要素も同じ1件に追加する。
    @Test func elementsAreAddedToOneSample() throws {
        let samples = AppearanceSamples(settings: try makeSettings(), tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(samples.configurations(colorScheme: .light, revision: 0, elements: []).count == 1)
        #expect(samples.configurations(colorScheme: .light, revision: 0, elements: [.boost, .media, .linkCard, .poll, .reactions]).count == 1)
        #expect(samples.configurations(colorScheme: .light, revision: 0, elements: [.boost, .reply]).count == 2)
        #expect(samples.configurations(colorScheme: .light, revision: 0, elements: [.nextPosts]).count == 3)
    }

    /// サンプルの高さは、再計測のトリガー（`fitRevision`）が変わったときのみ通知し、設定値を変えて高さが変わっただけでは通知しない。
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
        // 通知されるのはレイアウト完了後なので、2回目が届くまで待つ。設定値を変えたときにも通知していれば3回届く。
        try await waitUntil { heights.count >= 2 }
        #expect(heights.count == 2)
        #expect(heights[1] == samples.timeline.collectionView.collectionViewLayout.collectionViewContentSize.height)
    }

    /// レイアウトを置き換えて再計測すると、置き換えたレイアウトでの高さを通知する。再描画は値変更後に走るため、待たずに測ると変更前の高さが渡される。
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

    /// アクションバーを置かないレイアウトで、サンプルにアクションバーを追加したり外したりすると、同じサンプルの投稿も、アクションバーを出し入れして再描画する。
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

    /// ズーム可能なサンプルの背景は、並んだ投稿の上端から下端までに収まる。サンプルは縮小途中の行が切れないようクリッピングしないため、コンテンツより広がった背景はキャンバスの方眼の上に描画される。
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
            #expect(content.contains(view.frame), "\(type(of: view)) フレーム=\(view.frame) コンテンツ=\(collectionView.contentSize)")
        }
        let rows = cells.dropFirst().reduce(cells[0].frame) { $0.union($1.frame) }
        let background = collectionView.convert(preview.sampleBackgroundFrameForTesting, from: samples.timeline.view)
        #expect(abs(background.minY - rows.minY) < 0.5 && abs(background.maxY - rows.maxY) < 0.5, "背景=\(background) 行=\(rows)")
    }

    /// バンドルされたサンプル写真はすべて読み込め、アスペクト比の上限を示す写真はデフォルトの上限を超えている。上限ちょうどでは、設定値を変えてもサンプルが変わらないため。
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

    /// サンプルを並べ直すと、行の名前とアバターを新しいサンプルアカウントで描画する。
    /// サンプルアカウントは通信で取得しないため、キャッシュが最初に並べたサンプルのまま残ると、アニメーション版に切り替えたアバターが動かない。
    /// サンプルは、同じハンドルの実アカウントの表示設定（`userDisplays`）を参照せず、上書きもしない。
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

    /// サンプルのアバターと絵文字には、静止画と別に、複数フレームのアニメーション版がある。アニメーション再生設定の違いをプレビューで見せるため。
    /// アニメーション版も、ほかのサンプル画像と同じく、通信レイヤーを通さずに読み込む。
    @Test func samplesHaveAnimatedAvatar() async throws {
        let still = try #require(PreviewImages.avatarURL())
        let animated = try #require(await PreviewImages.animatedAvatarWhenReady())
        #expect(animated != still)
        let data = try await AppDependencies.imageData(from: animated)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetCount(source) > 1)
    }

    /// 光の高さと不透明度は、設定ではHDRのときの値を選び、ライトでHDRを使わずに描くときは、決まった割合で低く薄くする。
    /// デフォルトでは、設定へ移行する前にチューニングで決めていた値（高さ64ptと38pt、ライトの不透明度0.95と0.3）になる。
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

    /// アイコンを表示すると、光の項目はアイコンの位置を示す。非表示のときは、アイコンが出る光の範囲を示す。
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

    /// 「片方だけのときは全幅を光らせる」は、片方だけリアクションされたサンプル投稿の光を示す。両方リアクションされた投稿では、切り替えても見え方が変わらないため。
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

    /// アイコンを大きくして散らしても、アイコンは消えない。不透明度は、下の余白に収めて縮小後のサイズで、光源からの距離を測って決めるため。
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

    /// ダークモードまたはライトモードの一方にのみ効く項目を操作中は、プレビューをそのモードで描画する。その他の項目では端末のモードのまま描画する。
    @Test func appearanceSpecificItemsSwitchPreviewScheme() {
        #expect(AppearanceFocus.value(AppearanceCatalog.reactionGlowDarkOpacity).colorScheme == .dark)
        #expect(AppearanceFocus.value(AppearanceCatalog.reactionGlowLightOpacity).colorScheme == .light)
        #expect(AppearanceFocus.choice(.reactionGlowLightFavouriteColor).colorScheme == .light)
        #expect(AppearanceFocus.value(AppearanceCatalog.reactionGlowHeight).colorScheme == nil)
        #expect(AppearanceFocus.choice(.drawsReactionGlowInHDR).colorScheme == nil)
    }

    /// デフォルト値と範囲の両端で、サンプル投稿を並べてクラッシュせず、行の高さが有限になる。投稿は起動してすぐ描画するため、ある値でクラッシュすると起動するたびに落ちて設定画面に戻れなくなる。
    /// 高さはタイムラインのセルと同じく、十分に大きな高さを上限に、`fittingSizeLevel`の優先度で計測する。高さの決まらない制約があると、上限の高さまで伸びる。
    /// - Parameter extreme: 全項目を最小にするならfalse、最大にするならtrue、デフォルト値のままならnil。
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
            #expect(height.isFinite && height > 0 && height < 100_000, "サンプルの\(index)番目の高さが\(height)になりました")
        }
        // どの項目のハイライト位置を探しても、クラッシュしない。
        let preview = AppearancePreviewView(frame: CGRect(x: 0, y: 0, width: 402, height: 400))
        preview.apply(configurations)
        preview.layoutIfNeeded()
        let rows = preview.rowFrames()
        for item in AppearanceCatalog.values {
            _ = AppearanceHighlight(item)?.locate(in: rows)
        }
    }

    /// 間隔を示すハイライトバーの太さは、その項目の設定値と同じになる。バーがラベルのフレームから測られていると、文字の上下の余白の分だけずれる。
    /// 名前と時刻の最小の間隔は、名前が時刻に詰まった投稿で測る。
    @Test(arguments: AppearanceCatalog.values.filter { $0.unit == .point })
    func gapBandMatchesValue(item: AppearanceValue) throws {
        // ハイライト位置は描画時に参照された箇所から求めるため、メインアクター上で計算してから間隔を示す項目に絞る。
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
        let found = try #require(AppearanceHighlight(item)?.locate(in: preview.rowFrames()), "\(item.id)のハイライト位置がサンプルにありません")
        for rect in found.rects {
            let thickness = min(rect.width, rect.height)
            #expect(abs(thickness - value) <= 1, "\(item.id)のバーの太さが\(thickness)で、設定値\(value)と異なります")
        }
    }

    /// カードのセクションは「引用」のセクションで、サンプルのカードも引用だけにする。Xの投稿は設定でオンにしたときだけ表示するため、サンプルには出さない。
    @Test func embedSamplesAreQuotesOnly() throws {
        // Xの投稿を展開するようにしていても、サンプルには出さない。
        let settings = try makeSettings()
        settings.expandsXPosts = true
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        let configurations = samples.configurations(colorScheme: .light, revision: 0)

        #expect(configurations.contains { $0.embed?.id.hasPrefix("quote:") == true })
        #expect(!configurations.contains { $0.embed?.id.hasPrefix("x:") == true })
    }

    /// サンプルの行を幅402で並べ、行ごとのコンポーネントのフレームを返す。
    private func layOutSamples(_ settings: AppSettings, elements: Set<AppearanceSampleElement>? = nil, focus: AppearanceFocus? = nil) -> [AppearancePreviewFrames] {
        let preview = AppearancePreviewView(frame: CGRect(x: 0, y: 0, width: 402, height: 6_000))
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        preview.apply(samples.configurations(colorScheme: .light, revision: 0, elements: elements, focus: focus))
        preview.layoutIfNeeded()
        return preview.rowFrames() + accountRowFrames(samples, elements: elements)
    }

    /// サンプルに並べるアカウント行（`AppearanceSampleElement.accountRow`）の、コンポーネント配置。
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
        // ラベルのフレームは行の高さ分あるので、字面の下端（フレームの下端より上）より下から本文が始まれば重ならない。フレームの下端との差は数pt。
        #expect(body.minY >= secondary.maxY - 6)
    }
}

private extension AppearanceHighlight {
    /// 間隔を示すか。コンポーネントそのものを示すものは、太さが値と一致しないので除く。
    var measuresGap: Bool {
        switch self {
        case .verticalGap, .horizontalGap: true
        case .part(let part): [.mediaTileGaps, .pollOptionGaps, .cardLineGaps, .bodyLineGaps, .bodyParagraphGaps, .visibilitySymbolGap, .editedMarkGap, .nameTimeMinGap].contains(part)
        case .firstOf(let candidates): candidates.first?.measuresGap ?? false
        case .firstPart, .union: false
        }
    }
}

