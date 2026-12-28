import SciaCore
import SwiftUI
import Testing
import SciaTesting
import UIKit
@testable import Scia

/// 「外観」の「投稿」のすべての項目と選択肢について、変更前後のサンプル行にハイライトバーを重ねて画像に並べる。
/// ハイライト位置が実際に変わった部分と合っているか、切り替えて表示が崩れないかを、人が目視で確認するためのもの。
/// 確認するときだけ、`TEST_RUNNER_SCIA_APPEARANCE_SHEETS=1`を付けて実行する。画像はテストを実行したアプリの一時ディレクトリのAppearanceSheetsに出力し、別のMacで走らせた回では`DerivedData/test-files/AppearanceSheets`に届く。
@Suite(.scratch, .failureState)
@MainActor
struct AppearanceSheets {
    private static let width: CGFloat = 402
    private static let pairsPerSheet = 5

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SCIA_APPEARANCE_SHEETS"] != nil))
    func writeSheets() async throws {
        // 実行後に人が見る画像なので、テストの終わりに消さない。決まった名前に毎回上書きするため溜まらない。
        // swiftlint:disable:next test_file_without_scratch
        let directory = URL.temporaryDirectory.appending(path: "AppearanceSheets", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var pairs: [(title: String, before: UIImage, after: UIImage)] = []
        for item in AppearanceCatalog.values {
            let before = try Self.makeSettings()
            let after = try Self.makeSettings()
            // アクションバーは、レイアウトに置いたときだけサンプルに出るため、その項目は標準のレイアウトで比べる。
            if Self.actionBarItems.contains(item) || AppearanceTexts.actionBarCounts.values.contains(item) {
                before.postLayout = .standard
                after.postLayout = .standard
            }
            if AppearanceTexts.spoilerText.values.contains(item) {
                before.postLayout = Self.spoilerTextLayout
                after.postLayout = Self.spoilerTextLayout
            }
            let value = Self.changedValue(of: item)
            after.setValue(value, for: item)
            let highlight = AppearanceHighlight(item)
            let rows = Self.rows(showing: AppearancePage.home(of: item))
            let images = try await Self.renderPair(before: before, after: after, highlight: highlight, rows: rows)
            pairs.append(("\(item.id)「\(item.title)」 \(item.defaultValue) → \(value)", images.before, images.after))
        }
        // 通知の行の余白は、「外観」の「通知」の「余白」の画面と同じく、通知の行で比べる。
        for item in NotificationAppearanceCatalog.rowPadding.values {
            let before = try Self.makeSettings()
            let after = try Self.makeSettings()
            let value = Self.changedValue(of: item)
            after.setValue(value, for: item)
            let highlight = AppearanceHighlight(item)
            let images = try await Self.renderPair(before: before, after: after, highlight: highlight, rows: .notifications(NotificationAppearancePage.group("row").sampleGroups))
            pairs.append(("\(item.id)「\(item.title)」 \(item.defaultValue) → \(value)", images.before, images.after))
        }
        // 本文の右に小さく出すときにだけ効く項目と、効き方の変わる項目は、その並べ方でも並べる。
        for item in Self.besideBodyItems {
            let before = try Self.makeSettings()
            let after = try Self.makeSettings()
            before.appearance.mediaArrangement = .besideBody
            after.appearance.mediaArrangement = .besideBody
            let value = Self.changedValue(of: item)
            after.setValue(value, for: item)
            let highlight = AppearanceHighlight(item)
            let images = try await Self.renderPair(before: before, after: after, highlight: highlight)
            pairs.append(("本文の右に小さく \(item.id)「\(item.title)」 \(item.defaultValue) → \(value)", images.before, images.after))
        }
        // 引用とXの投稿を本文の右に出すときにだけ効き方の変わる項目は、その並べ方でも並べる。
        for item in Self.besideEmbedItems {
            let before = try Self.makeSettings()
            let after = try Self.makeSettings()
            for settings in [before, after] {
                settings.appearance.embedMediaArrangement = .besideBody
            }
            let value = Self.changedValue(of: item)
            after.setValue(value, for: item)
            let highlight = AppearanceHighlight(item)
            let images = try await Self.renderPair(before: before, after: after, highlight: highlight)
            pairs.append(("引用とXの投稿を右に \(item.id)「\(item.title)」 \(item.defaultValue) → \(value)", images.before, images.after))
        }
        // 名前を2段に分けるとき、アバターの下を空けないときにだけ効く項目と、効き方の変わる項目は、その並べ方でも並べる。
        for (title, layout, items) in Self.layoutVariants {
            for item in items {
                let before = try Self.makeSettings()
                let after = try Self.makeSettings()
                before.postLayout = layout
                after.postLayout = layout
                let value = Self.changedValue(of: item)
                after.setValue(value, for: item)
                let highlight = AppearanceHighlight(item)
                let images = try await Self.renderPair(before: before, after: after, highlight: highlight)
                pairs.append(("\(title) \(item.id)「\(item.title)」 \(item.defaultValue) → \(value)", images.before, images.after))
            }
        }
        // 通知の文字の選択肢は、投稿のサンプルに出る場所がないため並べない。この画像は投稿のサンプルだけで描画し、通知のサンプル画像は作っていない。
        let notificationTexts = Set(AppearanceTexts.notification.map(\.id))
        for choice in AppearanceChoice.allCases where !choice.isNotificationText(notificationTexts) {
            let before = try Self.makeSettings()
            let after = try Self.makeSettings()
            // 本文の右に小さく出すときにだけ効く選択肢は、その並べ方で比べる。
            if choice == .tiltsStackedPhotos {
                before.appearance.mediaArrangement = .besideBody
                after.appearance.mediaArrangement = .besideBody
            }
            // アクションバーにだけ効く選択肢は、アクションバーを出して比べる。
            if choice == .showsActionBarCounts || choice == .favouriteSymbol {
                before.postLayout = .standard
                after.postLayout = .standard
            }
            if choice.textID == AppearanceTexts.spoilerText.id {
                before.postLayout = Self.spoilerTextLayout
                after.postLayout = Self.spoilerTextLayout
            }
            let description = Self.change(choice, in: after)
            let rows: Rows = choice == .favouriteSymbol ? .posts([.actionBar, .reactionGlow]) : Self.rows(showing: AppearancePage.home(of: choice))
            let images = try await Self.renderPair(before: before, after: after, highlight: AppearanceHighlight(choice), rows: rows)
            pairs.append(("選択肢 \(choice) \(description)", images.before, images.after))
        }
        for (index, start) in stride(from: 0, to: pairs.count, by: Self.pairsPerSheet).enumerated() {
            let sheet = Self.sheet(Array(pairs[start..<min(start + Self.pairsPerSheet, pairs.count)]))
            let url = directory.appending(path: String(format: "sheet-%02d.png", index))
            try #require(sheet.pngData()).write(to: url)
        }
    }

    private static let layoutVariants: [(String, PostLayout, [AppearanceValue])] = [
        ("名前を2段", .standard(wrapsBelowAvatar: false, stacksNames: true), [AppearanceTexts.name.size, AppearanceTexts.handle.size]),
        ("アバターの下を空けない", .standard(wrapsBelowAvatar: true, stacksNames: false), [AppearanceCatalog.avatarSize, AppearanceCatalog.rowPaddingLeading]),
    ]

    /// パーツ「注意書きの文字」は組み込みのレイアウトに置いていないため、その文字の項目は、注意書きのボックスの代わりにこのパーツを置いて比べる。
    private static let spoilerTextLayout = PostLayout.standard.ensuring(.spoilerText, before: [.spoiler]).removing([.spoiler])

    private static let actionBarItems = AppearanceCatalog.groups.first { $0.id == AppearanceCatalog.actionBarGroupID }?.values ?? []

    private static let besideEmbedItems = [AppearanceCatalog.mediaBesideSide] + AppearanceCatalog.quotePadding.values

    private static let besideBodyItems = [AppearanceCatalog.mediaBesideSide]

    /// デフォルト値の設定。投稿コンテキストの補足部分の項目も確認できるよう、ブーストしたアカウントの表記は名前とハンドルにする。
    private static func makeSettings() throws -> AppSettings {
        let settings = AppSettings.isolated()
        settings.appearance.contextNameStyle = .nameAndAcct
        return settings
    }

    /// 変更後の値。違いが目視で分かる程度に、デフォルト値から動かす。
    private static func changedValue(of item: AppearanceValue) -> Double {
        let delta = switch item.unit {
        case .point: 10.0
        case .bodyTextOffset, .textOffset: 6.0
        case .ratio, .percent: (item.range.upperBound - item.range.lowerBound) * 0.25
        case .lines: 2.0
        // 上限の項目は、デフォルトより少なくしてサンプルの絵文字を大きくしないほうが、違いが分かる。
        case .count: -item.defaultValue
        // 太さは3段階動かす。RegularならBold、SemiboldならBlackになり、日本語でも違いが分かる。
        case .fontWeight: 3.0
        }
        let raised = item.defaultValue + delta
        return raised <= item.range.upperBound ? raised : max(item.defaultValue - delta, item.range.lowerBound)
    }

    /// 選択肢を変え、何から何に変えたかを返す。選択肢を足したら、ここにも足さないとコンパイルできない。
    static func change(_ choice: AppearanceChoice, in settings: AppSettings) -> String {
        func flip(_ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>) -> String {
            settings[keyPath: keyPath].toggle()
            return "→ \(settings[keyPath: keyPath])"
        }
        switch choice {
        case .contextNameStyle:
            settings.appearance.contextNameStyle = .acctOnly
            return "→ ハンドル"
        case .showsAvatarBorder: return flip(\.appearance.showsAvatarBorder)
        case .showsMediaBadges: return flip(\.appearance.showsMediaBadges)
        case .showsSeparators: return flip(\.appearance.showsSeparators)
        case .showsReplyLabel: return flip(\.appearance.showsReplyLabel)
        case .showsReplyLines: return flip(\.appearance.showsReplyLines)
        case .mediaDisplay:
            settings.mediaDisplay = .hidesAll
            return "→ 常に隠す"
        case .showsReactionGlow: return flip(\.appearance.showsReactionGlow)
        case .showsVisibilitySymbol(let visibility): return flip(\.appearance[showsVisibilitySymbol: visibility])
        case .editedMarkStyle:
            settings.appearance.editedMarkStyle = .symbol
            return "→ アイコン"
        case .editedMarkText:
            settings.appearance.editedMarkText = "✏️"
            return "→ ✏️"
        case .favouriteSymbol:
            settings.appearance.favouriteSymbol = FavouriteIcon.heart.outline
            return "→ ハート"
        case .editedMarkSymbol:
            // アイコンの中身は、アイコンを選んでいるときだけ効く。
            settings.appearance.editedMarkStyle = .symbol
            settings.appearance.editedMarkSymbol = "square.and.pencil"
            return "→ square.and.pencil"
        case .showsTextCustomEmojis(let text): return flip(\.appearance[showsCustomEmojis: text])
        case .animatesTextCustomEmojis(let text):
            settings.appearance[animatesCustomEmojis: text] = !(settings.appearance[animatesCustomEmojis: text] ?? true)
            return "→ \(settings.appearance[animatesCustomEmojis: text] ?? true)"
        case .showsLinkCardImage: return flip(\.appearance.showsLinkCardImage)
        case .showsLinkCardSite: return flip(\.appearance.showsLinkCardSite)
        case .animatesAvatars: return flip(\.animatesAvatars)
        case .timeStyle:
            settings.appearance.statusTimeStyle = .absolute
            return "→ 日時"
        case .glyphLanguage:
            settings.appearance.glyphLanguage = .simplifiedChinese
            return "→ 簡体字中国語"
        case .emojiStyle:
            settings.appearance.emojiStyle = .twemoji
            return "→ Twemoji"
        case .animatesCustomEmojis: return flip(\.animatesCustomEmojis)
        case .linkCardThumbnailSide:
            settings.appearance.linkCardThumbnailSide = .right
            return "→ 右"
        case .mediaArrangement:
            settings.appearance.mediaArrangement = .besideBody
            return "→ 本文の右に小さく"
        case .tiltsStackedPhotos:
            return flip(\.appearance.tiltsStackedPhotos)
        case .embedMediaArrangement:
            settings.appearance.embedMediaArrangement = .besideBody
            return "→ 本文の右に小さく"
        case .drawsReactionGlowInHDR: return flip(\.appearance.drawsReactionGlowInHDR)
        case .reactionGlowIcons:
            settings.appearance.reactionGlowIcons = .atBottom
            return "→ 下の端に1つずつ"
        case .reactionGlowFillsWidthWhenAlone: return flip(\.appearance.reactionGlowFillsWidthWhenAlone)
        case .reactionGlowLightFavouriteColor:
            settings.appearance.reactionGlowLightFavouriteColor = .yellow
            return "→ 黄色"
        case .showsActionBarCounts: return flip(\.appearance.showsActionBarCounts)
        }
    }

    /// 画像に描画するサンプル行。
    enum Rows {
        /// 投稿のサンプル。
        case posts(Set<AppearanceSampleElement>?)
        /// アカウント一覧の行。「全体」の画面を開いたときに並べる行。
        case accounts
        /// 通知のサンプルのうち、`groups`に含まれる分類のもの。
        case notifications(Set<AppearanceGroup.ID>)
    }

    /// 項目を並べる画面（`page`）のプレビューに合わせたサンプル行。「全体」の項目はアカウント一覧の行、ほかは投稿で描画する。
    private static func rows(showing page: AppearancePage?) -> Rows {
        page == .global ? .accounts : .posts(nil)
    }

    /// 変更前後のサンプルの同じ行を描画する。行は、変更前のサンプルでハイライト位置のある行にし、前になければ後で探す。
    /// 選択肢で要素が消えると、変更後のサンプルではハイライト位置が別の行で見つかり、別のサンプルどうしを並べて比べられなくなるため。
    private static func renderPair(before: AppSettings, after: AppSettings, highlight: AppearanceHighlight?, rows: Rows = .posts(nil)) async throws -> (before: UIImage, after: UIImage) {
        let builtBefore = try await build(settings: before, rows: rows)
        let builtAfter = try await build(settings: after, rows: rows)
        defer {
            builtBefore.window.isHidden = true
            builtAfter.window.isHidden = true
        }
        let row = highlight.flatMap { $0.locate(in: builtBefore.frames)?.row ?? $0.locate(in: builtAfter.frames)?.row }
        return (draw(builtBefore, highlight: highlight, row: row), draw(builtAfter, highlight: highlight, row: row))
    }

    /// 配置したサンプル行と、行ごとのコンポーネントのフレーム。行は配置先のビューが保持するため、描画完了までビューも保持する。
    private struct Built {
        /// サンプルを載せたウィンドウ。メディアのサムネイルは画面表示中のみ画像を読み込むため、ウィンドウに載せて配置する。
        let window: UIWindow
        let preview: AppearancePreviewView
        let rowViews: [any AppearancePreviewRow]
        let frames: [AppearancePreviewFrames]
    }

    /// サンプルを配置し、行内の画像を読み込み終えるまで待ってから再配置する。配置時点で未読み込みの画像は、あとから届いても生成済みのサンプル（絵文字アタッチメントなど）に反映されないため。
    private static func build(settings: AppSettings, rows: Rows) async throws -> Built {
        let first = try arrange(settings: settings, rows: rows)
        try await waitForImages(in: first.rowViews)
        first.window.isHidden = true
        return try arrange(settings: settings, rows: rows)
    }

    private static func arrange(settings: AppSettings, rows: Rows) throws -> Built {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 6_000)
        window.isHidden = false
        let preview = AppearancePreviewView(frame: CGRect(x: 0, y: 0, width: width, height: 6_000))
        window.addSubview(preview)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: now)
        let rowViews: [any AppearancePreviewRow]
        let frames: [AppearancePreviewFrames]
        switch rows {
        case .posts(let elements):
            preview.apply(samples.configurations(colorScheme: .light, revision: 0, elements: elements), showsSeparators: settings.appearance.showsSeparators)
            preview.layoutIfNeeded()
            rowViews = preview.rowViews
            frames = preview.rowFrames()
        case .accounts:
            let accountRows = accountRowViews(samples)
            accountRows.forEach(window.addSubview)
            rowViews = accountRows
            frames = accountRows.map { $0.previewFrames() }
        case .notifications(let groups):
            let notifications = NotificationAppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: now)
            preview.apply(notifications.configurations(groups: groups).compactMap { $0 as? any AppearancePreviewConfiguration }, showsSeparators: settings.appearance.showsSeparators)
            preview.layoutIfNeeded()
            rowViews = preview.rowViews
            frames = preview.rowFrames()
        }
        return Built(window: window, preview: preview, rowViews: rowViews, frames: frames)
    }

    /// `row`の行を、ハイライト位置にバーを重ねて描画する。その行にハイライト位置がなければそのまま描画し、`row`がなければハイライト位置がない旨を示す画像を返す。
    private static let drawer = HierarchyDrawer(limit: nil)

    private static func draw(_ built: Built, highlight: AppearanceHighlight?, row index: Int?) -> UIImage {
        guard let index, built.rowViews.indices.contains(index) else {
            return label("ハイライト位置がサンプルにない", size: CGSize(width: width, height: 40))
        }
        let row = built.rowViews[index]
        let found = highlight?.locate(in: [built.frames[index]])
        // `layer.render(in:)`では、SwiftUIで描画する部分（リアクションの件数など）が描画されない。
        let rendered = drawer.image(of: row)
        return UIGraphicsImageRenderer(bounds: row.bounds).image { context in
            UIColor.systemBackground.setFill()
            context.fill(row.bounds)
            rendered.draw(in: row.bounds)
            guard let found else { return }
            // コンポーネントは内部を隠さないよう外側に枠線を引き、間隔や余白のような領域は塗りつぶす。
            for rect in found.rects {
                var band = rect.insetBy(dx: min((rect.width - 2) / 2, 0), dy: min((rect.height - 2) / 2, 0))
                let encloses = found.style == .enclose
                if encloses {
                    band = band.insetBy(dx: -3, dy: -3)
                }
                UIColor.systemRed.withAlphaComponent(encloses ? 0.06 : 0.25).setFill()
                // fill(_:)は下のピクセルを置き換えるので、文字が隠れないよう重ねて塗る。
                context.fill(band, blendMode: .normal)
                UIColor.systemRed.setStroke()
                context.stroke(band)
            }
        }
    }

    /// 行内の画像（アバター、メディア、リンクカード）と、サンプルのカスタム絵文字画像を読み込み終えるまで待つ。読み込み完了前に描画すると、灰色の四角や空白になるため。
    private static func waitForImages(in rows: [any AppearancePreviewRow]) async throws {
        let store = AppDependencies.emojiImages
        let sources = PreviewImages.sampleSources()
        let emojis = Set([sources.avatar, sources.animatedAvatar].compactMap(\.self))
        for url in emojis {
            _ = store.animation(for: url)
        }
        try await waitUntil(state: {
            let emojiState = emojis.map { "\($0.lastPathComponent): still=\(store.image(for: $0) != nil) animation=\(store.hasFinishedLoadingAnimation(for: $0))" }
            let views = rows.flatMap { imageViews(in: $0) }.filter { !$0.hasLoadedImage }.map { "\(type(of: $0)) \($0.frame)" }
            return (emojiState + ["未読み込みのコンポーネント:"] + views).joined(separator: "\n")
        }) {
            emojis.allSatisfy { store.image(for: $0) != nil && store.hasFinishedLoadingAnimation(for: $0) }
                && rows.allSatisfy { imageViews(in: $0).allSatisfy(\.hasLoadedImage) }
        }
    }

    /// 表示されていて画像を読み込むコンポーネント。非表示のコンポーネント（写真を重ねるときの通常のタイルなど）と、URLのない（読み込まない）アバターは対象外のため除く。
    private static func imageViews(in view: UIView) -> [any MediaViewerSource] {
        view.subviews.flatMap { subview -> [any MediaViewerSource] in
            guard subview.isInVisibleHierarchy else { return [] }
            if let avatar = subview as? AvatarView { return avatar.loadingKey == nil ? [] : [avatar] }
            return ((subview as? any MediaViewerSource).map { [$0] } ?? []) + imageViews(in: subview)
        }
    }

    /// サンプルのアカウント一覧の行（`AppearanceSampleElement.accountRow`）。
    private static func accountRowViews(_ samples: AppearanceSamples) -> [any AppearancePreviewRow] {
        samples.entries(colorScheme: .light, elements: [.accountRow]).compactMap { entry in
            guard case .account(let account) = entry else { return nil }
            let view = samples.timeline.accountConfiguration(for: account, base: .cell()).makeContentView()
            let size = view.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            view.frame = CGRect(origin: .zero, size: size)
            view.layoutIfNeeded()
            return view as? AccountRowView
        }
    }

    private static func label(_ text: String, size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.systemYellow.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            (text as NSString).draw(at: CGPoint(x: 8, y: 8), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 16)])
        }
    }

    /// ペアごとに、タイトルと変更前後の画像を左右に並べる。
    private static func sheet(_ pairs: [(title: String, before: UIImage, after: UIImage)]) -> UIImage {
        let gap: CGFloat = 12
        let titleHeight: CGFloat = 28
        let heights = pairs.map { titleHeight + max($0.before.size.height, $0.after.size.height) + gap }
        let size = CGSize(width: width * 2 + gap * 3, height: heights.reduce(0, +) + gap)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemGray5.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var y = gap
            for (pair, height) in zip(pairs, heights) {
                (pair.title as NSString).draw(at: CGPoint(x: gap, y: y + 4), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 15), .foregroundColor: UIColor.black])
                pair.before.draw(at: CGPoint(x: gap, y: y + titleHeight))
                pair.after.draw(at: CGPoint(x: gap * 2 + width, y: y + titleHeight))
                y += height
            }
        }
    }
}

private extension AppearanceChoice {
    func isNotificationText(_ ids: Set<String>) -> Bool {
        textID.map(ids.contains) ?? false
    }

    /// テキスト種別ごとの選択肢なら、そのテキストのID。
    var textID: String? {
        switch self {
        case .showsTextCustomEmojis(let text), .animatesTextCustomEmojis(let text): text
        default: nil
        }
    }
}

private extension MediaViewerSource {
    /// 読み込むべき画像を読み込み終えたか。メディアタイルは、ぼかし表示中など画像自体を読み込まない場合もあるため、読み込み中でないかで判定する。
    var hasLoadedImage: Bool {
        if let tile = self as? MediaTileView { return !tile.isLoadingThumbnail }
        return loadedThumbnail != nil
    }
}
