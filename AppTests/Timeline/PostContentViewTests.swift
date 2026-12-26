import SciaCore
import Testing
import SciaTesting
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct PostContentViewTests {
    private func makeViewController() -> TimelineViewController {
        TimelineViewController(settings: .isolated(), refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
    }

    /// タイムラインのセルと同様に、十分大きな目標高さと`fittingSizeLevel`の垂直優先度で高さを計測する。
    private func fittingHeight(of configuration: PostContentConfiguration) -> CGFloat {
        configuration.makeContentView().systemLayoutSizeFitting(
            CGSize(width: 402, height: CGFloat.greatestFiniteMagnitude),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
    }

    private func status(content: String, reblogOf original: Status? = nil) throws -> Status {
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        return Status(id: base.id, createdAt: base.createdAt, account: base.account, content: content, spoilerText: "", url: nil, reblog: original)
    }

    @Test func reusedTimeLabelsFollowFontsAndDisplayChanges() throws {
        let controller = makeViewController()
        let base = try status(content: "<p>本文</p>")
        let post = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "", url: nil, editedAt: base.createdAt)
        let initial = controller.contentConfiguration(for: post, base: .cell())
        let reused = PostContentView(configuration: initial)
        let fixedNow = base.createdAt.addingTimeInterval(120)
        for size in [13, 30, 13] as [CGFloat] {
            for mark in [EditedMark.text("*"), .symbol("pencil"), .text("")] {
                for mode in 0..<4 {
                    var configuration = initial
                    configuration.metrics.timeFont = .systemFont(ofSize: size, weight: .bold)
                    configuration.metrics.editedFont = .systemFont(ofSize: size + 2, weight: .light)
                    configuration.editedMark = mark
                    configuration.showsTime = mode != 1
                    configuration.wrappingTextParts = mode == 2 ? [.time, .edited] : []
                    let fresh = PostContentView(configuration: configuration)
                    for view in [reused, fresh] {
                        view.now = { fixedNow }
                        view.configuration = configuration
                        let size = view.systemLayoutSizeFitting(CGSize(width: 320, height: 0))
                        view.frame = CGRect(origin: .zero, size: size)
                        view.layoutIfNeeded()
                    }
                    #expect(reused.bounds.size == fresh.bounds.size)
                    let actual = visibleLabels(in: reused)
                    let expected = visibleLabels(in: fresh)
                    #expect(actual.count == expected.count)
                    for (actual, expected) in zip(actual, expected) {
                        #expect(actual.attributedText?.string == expected.attributedText?.string)
                        #expect(actual.font == expected.font)
                        #expect(actual.frame == expected.frame)
                    }
                }
            }
        }
    }

    @Test func retainedAccessibilityElementTracksContentChanges() throws {
        let controller = makeViewController()
        let initial = controller.contentConfiguration(for: try status(content: "<p>最初の本文</p>"), base: .cell())
        let view = try #require(initial.makeContentView() as? PostContentView)
        let beforeReading = controller.contentConfiguration(for: try status(content: "<p>読む前に更新した本文</p>"), base: .cell())
        view.configuration = beforeReading
        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        #expect(element.accessibilityLabel?.contains("読む前に更新した本文") == true)
        let afterReading = controller.contentConfiguration(for: try status(content: "<p>読んだあとに更新した本文</p>"), base: .cell())
        view.configuration = afterReading
        #expect(element.accessibilityLabel?.contains("読んだあとに更新した本文") == true)
        #expect(element.accessibilityLabel?.contains("読む前に更新した本文") == false)
    }

    @Test(arguments: ["日本語の名前", "مرحبا بالعالم", "名前 🐈‍⬛ 👨‍👩‍👧‍👦", String(repeating: "長い名前", count: 12)], [CGFloat(320), 402])
    func sharedNameLayoutsPreservePostGeometry(name: String, width: CGFloat) throws {
        let base = try status(content: "<p>本文の位置を確かめる。Body text.</p>")
        let author = Account(id: "3", username: "carol", acct: "carol@example.social", displayName: name, avatar: nil)
        let post = Status(id: base.id, createdAt: base.createdAt, account: author, content: base.content, spoilerText: "", url: nil)
        let shared = makeViewController().contentConfiguration(for: post, base: .cell())
        #expect(shared.nameLayouts != nil)
        var original = shared
        original.nameLayouts = nil
        func geometry(_ configuration: PostContentConfiguration) throws -> (CGSize, AppearancePreviewFrames) {
            let view = try #require(configuration.makeContentView() as? PostContentView)
            let size = view.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            view.frame = CGRect(origin: .zero, size: size)
            view.layoutIfNeeded()
            return (size, view.previewFrames())
        }
        let expected = try geometry(original)
        let actual = try geometry(shared)
        #expect(actual.0 == expected.0)
        for part in [.nameGlyphs, .namePrimary, .nameSecondary, .bodyGlyphs, .avatar] as [AppearancePreviewPart] {
            #expect(actual.1[part] == expected.1[part], "\(part): shared=\(String(describing: actual.1[part])) original=\(String(describing: expected.1[part]))")
        }
    }

    /// 名前行をベースライン揃えにしたスタックは高さが定まらず、目標の高さまで伸びてセルがクラッシュしたことがある。
    @Test func heightFitsContentWhenMeasuredAgainstHugeTarget() throws {
        let short = makeViewController().contentConfiguration(for: try status(content: "<p>短い</p>"), base: .cell())
        let long = makeViewController().contentConfiguration(for: try status(content: "<p>" + String(repeating: "長い本文。", count: 40) + "</p>"), base: .cell())

        #expect(fittingHeight(of: short) < 200)
        #expect(fittingHeight(of: long) > fittingHeight(of: short))
    }

    /// 本文が1行でも、アバターの下に余白を残す。
    @Test func shortBodyKeepsMarginBelowAvatar() throws {
        let configuration = makeViewController().contentConfiguration(for: try status(content: "<p>短い</p>"), base: .cell())
        let metrics = configuration.metrics

        #expect(fittingHeight(of: configuration) >= metrics.margins.top + metrics.avatarSize + metrics.margins.bottom)
    }

    /// 本文が1行でアバターの方が下まで届く場合も、本文のテキスト領域を引き伸ばさず、余った高さは行の下余白に回す。
    /// UILabelは引き伸ばされたフレームの上下中央に文字を描画するため、伸ばすと本文が名前行から下にずれる。折りたたんだ注意書きのテキストも同じ。
    @Test(arguments: [false, true])
    func shortBodyIsNotStretchedToAvatarHeight(spoiler: Bool) throws {
        let base = try status(content: "<p>短い本文。Body text</p>")
        let post = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: spoiler ? "ネタバレ" : "", url: nil)
        var configuration = makeViewController().contentConfiguration(for: post, base: .cell())
        // 既定の大きさでは、1行の本文とアバターの下端がほぼ揃う。確実にアバターの方が下まで届くよう、アバターを大きくする。
        configuration.metrics.avatarSize = 80
        let view = configuration.makeContentView()
        let size = view.systemLayoutSizeFitting(CGSize(width: 360, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let body = try #require(postBodyView(in: view))
        let labels = visibleLabels(in: body)
        let metrics = configuration.metrics

        #expect(size.height >= metrics.margins.top + metrics.avatarSize + metrics.margins.bottom)
        #expect(!labels.isEmpty)
        for label in labels {
            #expect(abs(label.bounds.height - label.intrinsicContentSize.height) < 0.5, "\(label.text ?? "") label=\(label.bounds) intrinsic=\(label.intrinsicContentSize)")
        }
    }

    enum ShortRowShape: String, CaseIterable {
        case plain, boost, media, spoiler
    }

    /// タイムラインは行の高さをピクセル単位に丸めるため、行が要求する高さより1ピクセル未満だけ低くなることがある。
    /// 不足分をテキストラベルから削ると、UILabelは収まらない行を描画せず、本文の最終行が消えてしまう。
    /// 不足分は本文の下余白で吸収し、どのレイアウトパターンでもテキストラベルは必要な高さを保つ。
    @Test(arguments: ShortRowShape.allCases)
    func labelsKeepTheirHeightWhenRowIsSlightlyShort(shape: ShortRowShape) throws {
        let base = try status(content: "<p>急に全部のアプリが死んで何と思ったらclaudeにultrakillされてた</p>")
        let media = MediaAttachment(
            id: "1",
            type: .image,
            url: URL(string: "https://files.example.social/original/1.png"),
            previewUrl: URL(string: "https://files.example.social/small/1.png"),
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_475, height: 665))
        )
        let post = switch shape {
        case .plain: base
        case .boost: Status(id: "200", createdAt: base.createdAt, account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: base.account.avatar), content: "", spoilerText: "", url: nil, reblog: base)
        case .media: Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "", url: nil, mediaAttachments: [media])
        case .spoiler: Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "急に全部のアプリが死んで何と思ったらclaudeにultrakillされてた", url: nil)
        }
        let view = makeViewController().contentConfiguration(for: post, base: .cell()).makeContentView()
        let size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(x: 0, y: 0, width: size.width, height: size.height - 0.3)
        view.layoutIfNeeded()
        let labels = visibleLabels(in: view).filter { $0.intrinsicContentSize.height > 0 }

        #expect(labels.count >= 2)
        for label in labels {
            #expect(label.bounds.height >= label.intrinsicContentSize.height - 0.01, "\(label.text ?? "") label=\(label.bounds) intrinsic=\(label.intrinsicContentSize)")
        }
    }

    private func postBodyView(in view: UIView) -> PostBodyView? {
        for subview in view.subviews {
            if let body = subview as? PostBodyView ?? postBodyView(in: subview) { return body }
        }
        return nil
    }

    private func visibleLabels(in view: UIView) -> [UILabel] {
        view.subviews.filter { !$0.isHidden }.flatMap { subview in
            (subview as? UILabel).map { [$0] } ?? visibleLabels(in: subview)
        }
    }

    @Test func boostAddsRowAboveName() throws {
        let original = try status(content: "<p>短い</p>")
        let booster = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: original.account.avatar)
        let boost = Status(id: "200", createdAt: original.createdAt, account: booster, content: "", spoilerText: "", url: nil, reblog: original)
        let controller = makeViewController()

        #expect(fittingHeight(of: controller.contentConfiguration(for: boost, base: .cell())) > fittingHeight(of: controller.contentConfiguration(for: original, base: .cell())))
    }
    /// 公開以外の投稿は時刻の前に公開範囲アイコンを描画し、VoiceOverでは公開範囲を読み上げる。公開投稿には何も付けない。
    @Test(arguments: [(Status.Visibility.public, nil), (.unlisted, "ひかえめな公開"), (.private, "フォロワーのみ"), (.direct, "メンションした相手のみ")] as [(Status.Visibility, String?)])
    func visibilityIsShownBeforeTime(visibility: Status.Visibility, spokenTitle: String?) throws {
        let base = try status(content: "<p>短い</p>")
        let status = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "", url: nil, visibility: visibility, editedAt: base.createdAt)
        let configuration = makeViewController().contentConfiguration(for: status, base: .cell())
        let view = configuration.makeContentView()
        view.frame = CGRect(x: 0, y: 0, width: 402, height: view.systemLayoutSizeFitting(CGSize(width: 402, height: 0)).height)
        view.layoutIfNeeded()

        let labels = visibleLabels(in: view)
        let mark = try #require(labels.first { $0.text == "*" })
        let symbol = labels.first { label in label.attributedText.map { $0.length == 1 && $0.attribute(.attachment, at: 0, effectiveRange: nil) != nil } ?? false }
        #expect((symbol != nil) == (spokenTitle != nil))
        if let symbol {
            #expect(symbol.frame.maxX <= mark.frame.minX)
        }
        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        let label = try #require(element.accessibilityLabel)
        if let spokenTitle {
            #expect(label.contains("\(spokenTitle)、編集済み、"))
        } else {
            #expect(!label.contains("公開"))
        }
    }

    /// 公開範囲ごとのスイッチでアイコンを表示する公開範囲を切り替えられる。アイコンを非表示にしても、VoiceOverでは公開範囲を読み上げる。サーバー独自の公開範囲はすべてオフにしても表示する。
    @Test func visibilitySymbolFollowsItsSwitch() throws {
        let base = try status(content: "<p>短い</p>")
        func symbol(_ visibility: Status.Visibility, _ change: (inout AppearanceChoices) -> Void) throws -> (shown: Bool, spoken: String) {
            let controller = makeViewController()
            change(&controller.settings.appearance)
            let status = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "", url: nil, visibility: visibility)
            let configuration = controller.contentConfiguration(for: status, base: .cell())
            let view = configuration.makeContentView()
            view.frame = CGRect(x: 0, y: 0, width: 402, height: view.systemLayoutSizeFitting(CGSize(width: 402, height: 0)).height)
            view.layoutIfNeeded()
            let shown = visibleLabels(in: view).contains { label in label.attributedText.map { $0.length == 1 && $0.attribute(.attachment, at: 0, effectiveRange: nil) != nil } ?? false }
            let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
            return (shown, element.accessibilityLabel ?? "")
        }
        let hidden = try symbol(.unlisted) { $0.showsUnlistedVisibilitySymbol = false }
        #expect(!hidden.shown)
        #expect(hidden.spoken.contains("ひかえめな公開"))
        #expect(try symbol(.public) { $0.showsPublicVisibilitySymbol = true }.shown)
        #expect(try symbol(.custom(.limited)) { appearance in
            appearance.showsPublicVisibilitySymbol = false
            appearance.showsUnlistedVisibilitySymbol = false
            appearance.showsPrivateVisibilitySymbol = false
            appearance.showsDirectVisibilitySymbol = false
        }.shown)
    }

    /// 編集済みの表示は選択した文字またはアイコンで描画し、空文字なら描画しない。どの設定でもVoiceOverでは「編集済み」と読み上げる。
    @Test func editedMarkFollowsTheChoice() throws {
        let base = try status(content: "<p>短い</p>")
        func edited(_ change: (inout AppearanceChoices) -> Void) throws -> (labels: [UILabel], spoken: String) {
            let controller = makeViewController()
            change(&controller.settings.appearance)
            let status = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "", url: nil, editedAt: base.createdAt)
            let view = controller.contentConfiguration(for: status, base: .cell()).makeContentView()
            view.frame = CGRect(x: 0, y: 0, width: 402, height: view.systemLayoutSizeFitting(CGSize(width: 402, height: 0)).height)
            view.layoutIfNeeded()
            let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
            return (visibleLabels(in: view), element.accessibilityLabel ?? "")
        }
        let text = try edited { $0.editedMarkText = "✏️" }
        #expect(text.labels.contains { $0.attributedText?.string == "✏️" })
        #expect(text.spoken.contains("編集済み"))
        let symbol = try edited { $0.editedMarkStyle = .symbol }
        #expect(symbol.labels.contains { label in label.attributedText.map { $0.length == 1 && $0.attribute(.attachment, at: 0, effectiveRange: nil) != nil } ?? false })
        #expect(!symbol.labels.contains { $0.attributedText?.string == "*" })
        #expect(symbol.spoken.contains("編集済み"))
        let empty = try edited { $0.editedMarkText = "" }
        #expect(!empty.labels.contains { $0.attributedText?.string == "*" })
        #expect(empty.spoken.contains("編集済み"))
    }

    /// 絵文字の画像を取得したときや時刻表記が変わったときは、サイズが変わらない再描画のためレイアウトのやり直しが起きない。
    /// その後もアクセシビリティ要素は画面上のテキスト領域を指したままにする。フレームが空になると、VoiceOverで指でなぞってもその投稿にフォーカスが止まらない。
    @Test func accessibilityFrameSurvivesRedrawWithoutLayout() throws {
        let configuration = makeViewController().contentConfiguration(for: try status(content: "<p>短い</p>"), base: .cell())
        let view = configuration.makeContentView()
        let size = view.systemLayoutSizeFitting(CGSize(width: 360, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        let laidOut = element.accessibilityFrameInContainerSpace
        #expect(!laidOut.isEmpty)

        view.configuration = configuration
        view.layoutIfNeeded()
        #expect(element.accessibilityFrameInContainerSpace == laidOut)

        try #require(view as? PostContentView).refreshTime(now: try status(content: "<p>短い</p>").createdAt.addingTimeInterval(60 * 60 * 24 * 400))
        view.layoutIfNeeded()
        #expect(element.accessibilityFrameInContainerSpace == laidOut)
    }

    /// VoiceOverでは本文を1つの要素として読み上げるため、リンクはカスタムアクションから開く。ハッシュタグもタップと同様にタイムラインを開くアクションとして用意する。
    @Test func exposesLinksAsAccessibilityActions() throws {
        let content = #"<p>見て <a href="https://example.com/a"><span class="invisible">https://</span>example.com/a</a> <a href="https://example.social/tags/scia" class="mention hashtag" rel="tag">#<span>scia</span></a></p>"#
        var configuration = makeViewController().contentConfiguration(for: try status(content: content), base: .cell())
        var opened: [RichText.LinkDestination] = []
        configuration.onOpenLink = { opened.append($0) }
        let view = configuration.makeContentView()

        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        // プロフィールを開く操作は、本文の操作のあとに並ぶ。
        let actions = (element.accessibilityCustomActions ?? []).filter { !$0.name.hasSuffix("のプロフィール") }
        #expect(actions.map(\.name) == ["example.com/a", "#scia"])
        _ = actions.first?.actionHandler?(try #require(actions.first))
        #expect(opened == [.url(try #require(URL(string: "https://example.com/a")))])
    }
    /// 空行の多い本文の末尾のリンクもタップできる。タップ判定の位置がラベルの実際の描画位置と一致することを確認する。
    /// TextKit 1で再レイアウトすると空行のたびに行位置がUILabelの描画からずれ、末尾のリンクの判定が外れたことがある。
    @Test func linkAfterManyBlankLinesIsTappableWhereDrawn() throws {
        let content = #"<blockquote>これ系のセキュリティ系のお漏らしや脆弱性を見つけることは割とするんだけど、<br><br>純粋に煙たがられますね<br><br>普通の経営者って労働者を時間いっぱい働かすことに合理性があって、労働者はパンパンの状態で働く。その中で、セキュリティの指摘をするやつは、<br><br>経営者から見れば、経営不安にさせる指摘をする奴<br>労働者から見れば、余計な仕事を増やす奴<br><br>なので、いいことないですよ。<br>で、基本的には自分の個人情報ではなく、自分以外の顧客情報が洩れることになるので、経営者・労働者、双方にノーダメだったりする。そうすると<br><br>いかにセキュリティの脆弱性を見つけても、指摘したやつが問題や余計な仕事を増やす嫌な奴<br><br>になる。<br>だから煙たがられる。</blockquote><a href="https://x.com/kotauchisunsun/status/2111061896434782560" rel="nofollow noopener" target="_blank">https://x.com/kotauchisunsun/status/2111061896434782560</a>"#
        let configuration = makeViewController().contentConfiguration(for: try status(content: content), base: .cell())
        let view = configuration.makeContentView()
        let size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let label = try #require(linkLabel(in: view))
        let drawn = try #require(lowestLinkColoredPoint(in: label))

        let url = try #require(URL(string: "https://x.com/kotauchisunsun/status/2111061896434782560"))
        #expect(label.link(at: drawn) == .url(url), "label=\(label.bounds) drawn=\(drawn)")
    }

    /// 本文のラベル。本文は`PostBodyView`内にあるため子孫ビューから探し、注意書きなど他の`LinkLabel`は対象にしない。
    private func linkLabel(in view: UIView) -> LinkLabel? {
        if let body = view as? PostBodyView {
            return body.subviews.lazy.compactMap { $0 as? LinkLabel }.first
        }
        return view.subviews.lazy.compactMap(linkLabel(in:)).first
    }

    /// 右から左へ書く文字（RTL）のリンクも描画位置で選択できる。文字の端の座標は書字方向によって左右が入れ替わる。
    @Test func rightToLeftLinkIsTappableWhereDrawn() throws {
        let content = #"<p>אאאא <a href="https://example.com/rtl">בבבבבבבב</a> גגגג</p>"#
        let configuration = makeViewController().contentConfiguration(for: try status(content: content), base: .cell())
        let view = configuration.makeContentView()
        let size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let label = try #require(linkLabel(in: view))
        let drawn = try #require(lowestLinkColoredPoint(in: label))

        let url = try #require(URL(string: "https://example.com/rtl"))
        #expect(label.link(at: drawn) == .url(url), "label=\(label.bounds) drawn=\(drawn)")
    }

    /// ラベルを画像にレンダリングし、リンク色（tintColor）で描画されたピクセルのうち最下行の中央付近の座標を返す。
    private func lowestLinkColoredPoint(in label: UILabel) -> CGPoint? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: label.bounds, format: format).image { context in
            label.layer.render(in: context.cgContext)
        }
        guard let cgImage = image.cgImage, let data = cgImage.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        let bytesPerPixel = cgImage.bitsPerPixel / 8
        // 青成分が強く赤成分が弱いピクセルをリンクテキストとみなす。
        func isLink(_ x: Int, _ y: Int) -> Bool {
            let offset = y * cgImage.bytesPerRow + x * bytesPerPixel
            let blue = Int(bytes[offset]), red = Int(bytes[offset + 2]), alpha = Int(bytes[offset + 3])
            return alpha > 100 && blue > 150 && red < 100
        }
        var rows: [Int] = []
        var columns: [Int] = []
        for y in 0..<cgImage.height {
            let hits = (0..<cgImage.width).filter { isLink($0, y) }
            if !hits.isEmpty {
                rows.append(y)
                columns += hits
            }
        }
        guard let bottom = rows.last else { return nil }
        // 最下行のピクセル群における上下の中央付近。
        var top = bottom
        while rows.contains(top - 1) || rows.contains(top - 2) { top -= 1 }
        let lineColumns = (top...bottom).flatMap { y in (0..<cgImage.width).filter { isLink($0, y) } }
        guard let minX = lineColumns.min(), let maxX = lineColumns.max() else { return nil }
        return CGPoint(x: CGFloat(minX + maxX) / 2, y: CGFloat(top + bottom) / 2)
    }

    private func warnedStatus(spoilerText: String = "") throws -> Status {
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let warning = FilterResult(filter: FilterResult.Filter(id: "1", title: "そば", context: [.home], filterAction: .warn))
        return Status(id: base.id, createdAt: base.createdAt, account: base.account, content: "<p>警告で折りたたんだ本文。</p>", spoilerText: spoilerText, url: nil, filtered: [warning])
    }

    private func makeFilteringViewController() -> TimelineViewController {
        let controller = makeViewController()
        controller.filterWarnings = FilterWarnings(filtering: StatusFiltering(context: .home, myAccountID: nil))
        return controller
    }

    /// フィルターの警告を開いても、警告のボックスを残し、注意書きと同じく閉じ直せる。
    @Test func revealedFilterWarningKeepsBoxAndClosesAgain() throws {
        let controller = makeFilteringViewController()
        let status = try warnedStatus()
        let collapsed = controller.contentConfiguration(for: status, base: .cell())
        controller.toggleSpoiler(.filter, of: status)
        let revealed = controller.contentConfiguration(for: status, base: .cell())

        #expect(collapsed.filterWarning?.isCollapsed == true)
        #expect(revealed.filterWarning?.isCollapsed == false, "警告を開いたら、警告のボックスがなくなりました")
        #expect(fittingHeight(of: revealed) > fittingHeight(of: collapsed))
        let element = try #require(revealed.makeContentView().accessibilityElements?.first as? UIAccessibilityElement)
        #expect(element.accessibilityLabel?.contains("警告で折りたたんだ本文") == true)
        #expect((element.accessibilityCustomActions ?? []).filter { !$0.name.hasSuffix("のプロフィール") }.map(\.name) == ["投稿を隠す"])

        controller.toggleSpoiler(.filter, of: status)
        #expect(controller.contentConfiguration(for: status, base: .cell()).filterWarning?.isCollapsed == true, "開いた警告を閉じ直せません")
    }

    /// 警告と注意書きのある投稿は、警告を開くと、警告のボックスの下に、折りたたんだ注意書きのボックスを並べる。
    @Test func revealedFilterWarningShowsSpoilerBelow() throws {
        let controller = makeFilteringViewController()
        let status = try warnedStatus(spoilerText: "ネタバレ")
        let collapsedView = controller.contentConfiguration(for: status, base: .cell()).makeContentView()
        let collapsed = try #require(collapsedView.accessibilityElements?.first as? UIAccessibilityElement)
        #expect(collapsed.accessibilityLabel?.contains("ネタバレ") == false, "警告で折りたたんでいるのに、注意書きを出しています")

        controller.toggleSpoiler(.filter, of: status)
        let revealed = controller.contentConfiguration(for: status, base: .cell())
        #expect(revealed.filterWarning?.isCollapsed == false)
        #expect(revealed.spoiler?.isCollapsed == true)
        let element = try #require(revealed.makeContentView().accessibilityElements?.first as? UIAccessibilityElement)
        #expect(element.accessibilityLabel?.contains("注意書き、ネタバレ") == true)
        #expect(element.accessibilityLabel?.contains("警告で折りたたんだ本文") == false, "注意書きで折りたたんでいるのに、本文を読んでいます")
        #expect((element.accessibilityCustomActions ?? []).filter { !$0.name.hasSuffix("のプロフィール") }.map(\.name) == ["投稿を隠す", "本文を表示"])
    }

    private func spoilerStatus() throws -> Status {
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let content = #"<p>注意書きの下の本文。<a href="https://example.com/a">example.com/a</a></p>"#
        return Status(id: base.id, createdAt: base.createdAt, account: base.account, content: content, spoilerText: "ネタバレ", url: nil)
    }

    /// 折りたたんでいる間は注意書きだけを出し、開くと本文の分だけ高くなる。
    @Test func collapsedSpoilerHidesBody() throws {
        let controller = makeViewController()
        let status = try spoilerStatus()
        let collapsed = controller.contentConfiguration(for: status, base: .cell())
        controller.toggleSpoiler(of: status)
        let expanded = controller.contentConfiguration(for: status, base: .cell())

        #expect(collapsed.spoiler?.isCollapsed == true)
        #expect(expanded.spoiler?.isCollapsed == false)
        #expect(fittingHeight(of: expanded) > fittingHeight(of: collapsed))
    }

    /// VoiceOverでは、折りたたんでいる間は本文を読み上げず、本文のリンクも出さない。開閉はカスタムアクションから行う。
    @Test func collapsedSpoilerReadsOnlyWarning() throws {
        let controller = makeViewController()
        let status = try spoilerStatus()
        var configuration = controller.contentConfiguration(for: status, base: .cell())
        var toggled = 0
        configuration.onToggleSpoiler = { _ in toggled += 1 }
        let view = configuration.makeContentView()

        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        let label = try #require(element.accessibilityLabel)
        #expect(label.contains("注意書き、ネタバレ"))
        #expect(!label.contains("本文"))
        let actions = (element.accessibilityCustomActions ?? []).filter { !$0.name.hasSuffix("のプロフィール") }
        #expect(actions.map(\.name) == ["本文を表示"])
        _ = actions.first?.actionHandler?(try #require(actions.first))
        #expect(toggled == 1)
    }

    @Test func expandedSpoilerReadsBodyAndLinks() throws {
        let controller = makeViewController()
        let status = try spoilerStatus()
        controller.toggleSpoiler(of: status)
        let view = controller.contentConfiguration(for: status, base: .cell()).makeContentView()

        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        #expect(element.accessibilityLabel?.contains("注意書きの下の本文") == true)
        #expect((element.accessibilityCustomActions ?? []).filter { !$0.name.hasSuffix("のプロフィール") }.map(\.name) == ["本文を隠す", "example.com/a"])
    }

    /// 指定座標のタップを受け取るビュー。ヒットしたビューから親へたどり、タップジェスチャーを持つ最初のビューを返す。なければ行全体の選択に渡る。
    private func tapTarget(in view: UIView, at point: CGPoint) -> UIView? {
        var target = view.hitTest(point, with: nil)
        while let current = target, current !== view {
            if (current.gestureRecognizers ?? []).contains(where: { $0 is UITapGestureRecognizer }) { return current }
            target = current.superview
        }
        return nil
    }

    private func subviews<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { subview in [subview as? T].compactMap(\.self) + subviews(of: type, in: subview) }
    }

    /// 名前行はタップを受けず、行全体の選択に渡す。投稿者はアバターで、ブーストしたアカウントは上の行のアバターと名前で開く。
    @Test func nameRowPassesTapToRow() throws {
        let original = try status(content: "<p>短い</p>")
        let booster = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: original.account.avatar)
        let boost = Status(id: "200", createdAt: original.createdAt, account: booster, content: "", spoilerText: "", url: nil, reblog: original)
        let configuration = makeViewController().contentConfiguration(for: boost, base: .cell())
        let view = configuration.makeContentView()
        let size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let metrics = configuration.metrics
        let avatar = try #require(subviews(of: AvatarView.self, in: view).first { $0.frame.width == metrics.avatarSize })
        let contextLabel = try #require(subviews(of: FadingLabel.self, in: view).first { !$0.isHidden })
        let avatarFrame = avatar.convert(avatar.bounds, to: view)

        // 名前の行はアバターの上端から始まる。左の名前と右端の時刻のどちらも受けない。
        let nameY = avatarFrame.minY + 5
        #expect(tapTarget(in: view, at: CGPoint(x: avatarFrame.maxX + 20, y: nameY)) == nil)
        #expect(tapTarget(in: view, at: CGPoint(x: view.bounds.maxX - metrics.margins.trailing - 4, y: nameY)) == nil)
        #expect(tapTarget(in: view, at: CGPoint(x: avatarFrame.midX, y: avatarFrame.midY)) === avatar)
        let contextPoint = contextLabel.convert(CGPoint(x: contextLabel.bounds.midX, y: contextLabel.bounds.midY), to: view)
        #expect(tapTarget(in: view, at: contextPoint) === contextLabel)
    }
}

extension PostContentViewTests {
    /// アバターや投稿コンテキストのタップで開くプロフィールは、VoiceOverでは投稿要素のカスタムアクションで開く。
    @Test func profilesOpenFromVoiceOverActions() throws {
        let original = try status(content: "<p>元の投稿</p>")
        let base = try status(content: "")
        let bob = Account(id: "booster", username: "bob", acct: "bob", displayName: "Bob", avatar: nil)
        let boost = Status(id: base.id, createdAt: base.createdAt, account: bob, content: "", spoilerText: "", url: nil, reblog: original)
        var configuration = makeViewController().contentConfiguration(for: boost, base: .cell())
        var opened: [String] = []
        configuration.onOpenAccount = { opened.append("author") }
        configuration.onOpenContextAccount = { opened.append("booster") }
        let view = configuration.makeContentView()
        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        let actions = element.accessibilityCustomActions ?? []

        let author = try #require(actions.first { $0.name == "\(original.account.displayNameOrUsername)のプロフィール" })
        let booster = try #require(actions.first { $0.name == "\(boost.account.displayNameOrUsername)のプロフィール" })
        _ = author.actionHandler?(author)
        _ = booster.actionHandler?(booster)

        #expect(opened == ["author", "booster"])
    }

    /// 返信ラベルのように選択できない投稿コンテキストには、プロフィールを開くアクションを付けない。
    @Test func contextWithoutAccountHasNoProfileAction() throws {
        var configuration = makeViewController().contentConfiguration(for: try status(content: "<p>短い</p>"), base: .cell())
        configuration.onOpenAccount = {}
        configuration.onOpenContextAccount = {}
        let view = configuration.makeContentView()
        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)

        #expect((element.accessibilityCustomActions ?? []).filter { $0.name.hasSuffix("のプロフィール") }.count == 1)
    }
}

extension PostContentViewTests {
    private func emojiPNG() throws -> Data {
        try #require(UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }.pngData())
    }

    /// 名前と本文の両方にカスタム絵文字がある投稿を、絵文字画像を取得済みの状態でレイアウトし、各部品のフレームを返す。
    private func emojiPostFrames(nameScale: Double, bodyScale: Double, nameUnicodeScale: Double = 1, bodyUnicodeScale: Double = 1) async throws -> AppearancePreviewFrames {
        let url = try #require(URL(string: "https://example.social/emoji/blobcat.png"))
        let blobcat = CustomEmoji(shortcode: "blobcat", url: url, staticUrl: url)
        let png = try emojiPNG()
        let store = EmojiImageStore { _ in png }
        _ = store.image(for: url)
        try await waitUntil { store.image(for: url) != nil }
        let settings = AppSettings.isolated()
        settings.setValue(nameScale, for: try #require(AppearanceTexts.name.customEmojiScale))
        settings.setValue(bodyScale, for: try #require(AppearanceTexts.body.customEmojiScale))
        settings.setValue(nameUnicodeScale, for: try #require(AppearanceTexts.name.emojiScale))
        settings.setValue(bodyUnicodeScale, for: try #require(AppearanceTexts.body.emojiScale))
        let base = try status(content: "")
        let author = Account(id: "3", username: "carol", acct: "carol", displayName: "名前 :blobcat: 😀", avatar: nil, emojis: [blobcat])
        let post = Status(id: base.id, createdAt: base.createdAt, account: author, content: "<p>本文 :blobcat: の絵文字 😀</p><p>最後の段落 :blobcat: 😀</p>", spoilerText: "", url: nil, emojis: [blobcat])
        let controller = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: store, avatarImages: .offline)
        let view = try #require(controller.contentConfiguration(for: post, base: .cell()).makeContentView() as? PostContentView)
        let size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        return view.previewFrames()
    }

    /// 本文のカスタム絵文字を大きくしても、1行目の絵文字が上へ伸びて名前の行に重ならない。
    @Test(arguments: [1.0, 2.0, 4.0])
    func largeBodyEmojiStaysBelowNameRow(scale: Double) async throws {
        let frames = try await emojiPostFrames(nameScale: 1, bodyScale: scale, bodyUnicodeScale: scale)
        let name = try #require(frames[.nameGlyphs]?.first)
        let emojis = (frames[.customEmojis] ?? []) + (frames[.unicodeEmojis] ?? [])

        #expect(!emojis.isEmpty)
        for emoji in emojis {
            #expect(emoji.minY >= name.maxY, "絵文字=\(emoji) 名前の字面=\(name)")
        }
    }

    /// 名前の絵文字を大きくしても、字面の中心より下へ伸びた分で、本文の1行目に重ならない。
    @Test(arguments: [1.0, 4.0])
    func largeNameEmojiStaysAboveBody(scale: Double) async throws {
        let frames = try await emojiPostFrames(nameScale: scale, bodyScale: 1, nameUnicodeScale: scale)
        let body = try #require(frames[.bodyGlyphs]?.first)
        let name = try #require(frames[.nameGlyphs]?.first)
        let emojis = (frames[.nameCustomEmojis] ?? []) + (frames[.nameUnicodeEmojis] ?? [])

        #expect(name.maxY <= body.minY + 0.01)
        for emoji in emojis {
            #expect(emoji.maxY <= body.minY + 0.01, "絵文字=\(emoji) 本文の字面=\(body)")
        }
    }

    /// 本文の絵文字を大きくしても、最初と最後の段落で絵文字がはみ出した分を本文の字面領域に含め、上下の部品との間隔をそこから測る。
    /// 等倍の絵文字も上下がフォントのascenderとdescenderまであり、em枠の字面から少しはみ出す。拡大してもはみ出す長さはそれと同じにする。
    @Test func largeBodyEmojiIsInsideBodyGlyphs() async throws {
        let frames = try await emojiPostFrames(nameScale: 1, bodyScale: 4, bodyUnicodeScale: 4)
        let body = try #require(frames[.bodyGlyphs]?.first)
        let emojis = (frames[.customEmojis] ?? []) + (frames[.unicodeEmojis] ?? [])
        let font = PostTypography(settings: .isolated()).font(.body)
        let above = font.ascender - font.pointSize * GlyphMetrics.emBoxAscent
        let below = -font.descender - font.pointSize * GlyphMetrics.emBoxDescent

        #expect(emojis.count >= 4)
        for emoji in emojis {
            #expect(emoji.minY >= body.minY - above - 0.5 && emoji.maxY <= body.maxY + below + 0.5, "絵文字=\(emoji) 本文の字面=\(body)")
        }
    }

    /// 行数制限で省略して描画する本文（通知の再掲など）は、表示上の最終行の段落が特定できないため、最後の段落でなくても大きい絵文字のはみ出し分を下余白に含める。
    @Test func truncatedBodyReservesEmojiBelowFromAnyParagraph() {
        let font = UIFont.preferredFont(forTextStyle: .body)
        var renderer = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        renderer.unicodeEmojiScale = 4
        let text = renderer.render(RichText(blocks: [
            RichText.Block(inlines: [.text("文😀", [])]),
            RichText.Block(inlines: [.text("切れて見えない最後の段落", [])]),
        ]))
        let below = RichTextRenderer.emojiExtent(in: text, range: NSRange(location: 0, length: text.length)).below

        #expect(GlyphMetrics.textBottomInset(of: text, isTruncated: true) >= below - 0.01 + font.pointSize * GlyphMetrics.emBoxDescent + font.descender)
        #expect(GlyphMetrics.textBottomInset(of: text, isTruncated: true) > GlyphMetrics.textBottomInset(of: text))
    }

    /// Unicode絵文字が既定の1倍でも、名前と本文のUnicode絵文字のフレームを返す。返さないと、「外観」の「投稿」で既定値に戻した際、
    /// ハイライト範囲が絵文字から名前行や本文全体に切り替わってしまう。フレームは拡大時と同様、描画される絵文字のフレームにする。
    @Test func unscaledUnicodeEmojisHaveFrames() async throws {
        let frames = try await emojiPostFrames(nameScale: 1, bodyScale: 1)
        let name = try #require(frames[.nameUnicodeEmojis])
        let body = try #require(frames[.unicodeEmojis])
        let font = PostTypography(settings: .isolated()).font(.body)

        #expect(name.count == 1)
        #expect(body.count == 2)
        for emoji in body {
            #expect(abs(emoji.height - EmojiFont.glyphHeight(of: font)) < 0.5, "絵文字=\(emoji)")
        }
    }

    /// 名前と本文のカスタム絵文字は、それぞれの設定の割合で大きさを変える。
    @Test func nameAndBodyEmojiScaleIndependently() async throws {
        let plain = try await emojiPostFrames(nameScale: 1, bodyScale: 1)
        let scaled = try await emojiPostFrames(nameScale: 2, bodyScale: 3)
        let plainName = try #require(plain[.nameCustomEmojis]?.first)
        let plainBody = try #require(plain[.customEmojis]?.first)
        let scaledName = try #require(scaled[.nameCustomEmojis]?.first)
        let scaledBody = try #require(scaled[.customEmojis]?.first)

        #expect(abs(scaledName.height - plainName.height * 2) < 1, "名前: \(plainName.height) → \(scaledName.height)")
        #expect(abs(scaledBody.height - plainBody.height * 3) < 1, "本文: \(plainBody.height) → \(scaledBody.height)")
    }
}
