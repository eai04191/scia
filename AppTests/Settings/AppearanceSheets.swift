import SciaCore
import SwiftUI
import Testing
import SciaTesting
import UIKit
@testable import Scia

/// 「投稿の見た目」のすべての項目と選択肢について、変える前と後の見本の行を、示す場所の帯を重ねて画像に並べる。
/// 示す場所が実際に変わった部分と合っているか、切り替えて表示が崩れないかを、人が目で確かめるためのもの。
/// 確かめるときだけ、`TEST_RUNNER_SCIA_APPEARANCE_SHEETS=1`を付けて走らせる。画像はテストを走らせたアプリの一時フォルダーのAppearanceSheetsに書く。
@Suite(.scratch, .failureState)
@MainActor
struct AppearanceSheets {
    private static let width: CGFloat = 402
    private static let pairsPerSheet = 5

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SCIA_APPEARANCE_SHEETS"] != nil))
    func writeSheets() throws {
        // 走らせたあとに人が見る画像なので、テストの終わりに消さない。決まった名前に毎回書き直すので溜まらない
        // swiftlint:disable:next test_file_without_scratch
        let directory = URL.temporaryDirectory.appending(path: "AppearanceSheets", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var pairs: [(title: String, before: UIImage, after: UIImage)] = []
        for item in AppearanceCatalog.values {
            let before = try Self.makeSettings()
            let after = try Self.makeSettings()
            // アクションバーは、レイアウトに置いたときだけ見本に出るので、その項目は標準のレイアウトで比べる。
            if Self.actionBarItems.contains(item) {
                before.postLayout = .standard
                after.postLayout = .standard
            }
            let value = Self.changedValue(of: item)
            after.setValue(value, for: item)
            let highlight = AppearanceHighlight(item)
            pairs.append((
                "\(item.id)「\(item.title)」 \(item.defaultValue) → \(value)",
                Self.render(settings: before, highlight: highlight),
                Self.render(settings: after, highlight: highlight)
            ))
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
            pairs.append((
                "本文の右に小さく \(item.id)「\(item.title)」 \(item.defaultValue) → \(value)",
                Self.render(settings: before, highlight: highlight),
                Self.render(settings: after, highlight: highlight)
            ))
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
            pairs.append((
                "引用とXの投稿を右に \(item.id)「\(item.title)」 \(item.defaultValue) → \(value)",
                Self.render(settings: before, highlight: highlight),
                Self.render(settings: after, highlight: highlight)
            ))
        }
        // 名前を2段に分けるとき、アイコンの下を空けないときにだけ効く項目と、効き方の変わる項目は、その並べ方でも並べる。
        for (title, layout, items) in Self.layoutVariants {
            for item in items {
                let before = try Self.makeSettings()
                let after = try Self.makeSettings()
                before.postLayout = layout
                after.postLayout = layout
                let value = Self.changedValue(of: item)
                after.setValue(value, for: item)
                let highlight = AppearanceHighlight(item)
                pairs.append((
                    "\(title) \(item.id)「\(item.title)」 \(item.defaultValue) → \(value)",
                    Self.render(settings: before, highlight: highlight),
                    Self.render(settings: after, highlight: highlight)
                ))
            }
        }
        for choice in AppearanceChoice.allCases {
            let before = try Self.makeSettings()
            let after = try Self.makeSettings()
            // 本文の右に小さく出すときにだけ効く選択肢は、その並べ方で比べる。
            if choice == .tiltsStackedPhotos {
                before.appearance.mediaArrangement = .besideBody
                after.appearance.mediaArrangement = .besideBody
            }
            // アクションバーにだけ効く選択肢は、アクションバーを出して比べる。
            if choice == .showsActionBarCounts {
                before.postLayout = .standard
                after.postLayout = .standard
            }
            let description = Self.change(choice, in: after)
            pairs.append((
                "選択肢 \(choice) \(description)",
                Self.render(settings: before, highlight: choice.highlight),
                Self.render(settings: after, highlight: choice.highlight)
            ))
        }
        for (index, start) in stride(from: 0, to: pairs.count, by: Self.pairsPerSheet).enumerated() {
            let sheet = Self.sheet(Array(pairs[start..<min(start + Self.pairsPerSheet, pairs.count)]))
            let url = directory.appending(path: String(format: "sheet-%02d.png", index))
            try #require(sheet.pngData()).write(to: url)
        }
    }

    private static let layoutVariants: [(String, PostLayout, [AppearanceValue])] = [
        ("名前を2段", .standard(wrapsBelowAvatar: false, stacksNames: true), [AppearanceCatalog.namePrimaryText, AppearanceCatalog.nameSecondaryText]),
        ("アイコンの下を空けない", .standard(wrapsBelowAvatar: true, stacksNames: false), [AppearanceCatalog.avatarSize, AppearanceCatalog.rowPaddingLeading]),
    ]

    private static let actionBarItems = AppearanceCatalog.groups.first { $0.id == AppearanceCatalog.actionBarGroupID }?.values ?? []

    private static let besideEmbedItems = [AppearanceCatalog.mediaBesideSide, AppearanceCatalog.xPostMediaSpacing, AppearanceCatalog.xPostPadding]

    private static let besideBodyItems = [AppearanceCatalog.mediaBesideSide]

    /// 既定値の設定。前置きの添える部分の項目も確かめられるよう、ブーストした人の表記は名前とハンドルにする。
    private static func makeSettings() throws -> AppSettings {
        let settings = AppSettings.isolated()
        settings.appearance.contextNameStyle = .nameAndAcct
        return settings
    }

    /// 変えた後の値。違いが目で分かるくらい、既定値から動かす。
    private static func changedValue(of item: AppearanceValue) -> Double {
        let delta = switch item.unit {
        case .point: 10.0
        case .bodyTextOffset, .textOffset: 6.0
        case .ratio, .percent: (item.range.upperBound - item.range.lowerBound) * 0.25
        case .lines: 2.0
        // 上限の項目は、既定より少なくして見本の絵文字を大きくしないほうが、違いが分かる。
        case .count: -item.defaultValue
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
        case .boldsName: return flip(\.appearance.boldsName)
        case .showsAvatarBorder: return flip(\.appearance.showsAvatarBorder)
        case .showsMediaBadges: return flip(\.appearance.showsMediaBadges)
        case .boldsLinkCardTitle: return flip(\.appearance.boldsLinkCardTitle)
        case .showsSeparators: return flip(\.appearance.showsSeparators)
        case .showsReplyLabel: return flip(\.appearance.showsReplyLabel)
        case .showsReplyLines: return flip(\.appearance.showsReplyLines)
        case .showsReadMore: return flip(\.appearance.showsReadMore)
        case .mediaDisplay:
            settings.mediaDisplay = .hidesAll
            return "→ 常に隠す"
        case .showsEmbedAvatar: return flip(\.appearance.showsEmbedAvatar)
        case .showsReactionGlow: return flip(\.appearance.showsReactionGlow)
        case .showsCustomEmojis: return flip(\.appearance.showsCustomEmojis)
        case .showsNameCustomEmojis: return flip(\.appearance.showsNameCustomEmojis)
        case .showsContextCustomEmojis: return flip(\.appearance.showsContextCustomEmojis)
        case .showsSpoilerCustomEmojis: return flip(\.appearance.showsSpoilerCustomEmojis)
        case .showsSpoilerTextCustomEmojis: return flip(\.appearance.showsSpoilerTextCustomEmojis)
        case .showsPollCustomEmojis: return flip(\.appearance.showsPollCustomEmojis)
        case .showsQuoteCustomEmojis: return flip(\.appearance.showsQuoteCustomEmojis)
        case .animatesNameCustomEmojis:
            settings.appearance.animatesNameCustomEmojis = !(settings.appearance.animatesNameCustomEmojis ?? true)
            return "→ \(settings.appearance.animatesNameCustomEmojis ?? true)"
        case .animatesContextCustomEmojis:
            settings.appearance.animatesContextCustomEmojis = !(settings.appearance.animatesContextCustomEmojis ?? true)
            return "→ \(settings.appearance.animatesContextCustomEmojis ?? true)"
        case .animatesBodyCustomEmojis:
            settings.appearance.animatesBodyCustomEmojis = !(settings.appearance.animatesBodyCustomEmojis ?? true)
            return "→ \(settings.appearance.animatesBodyCustomEmojis ?? true)"
        case .animatesSpoilerCustomEmojis:
            settings.appearance.animatesSpoilerCustomEmojis = !(settings.appearance.animatesSpoilerCustomEmojis ?? true)
            return "→ \(settings.appearance.animatesSpoilerCustomEmojis ?? true)"
        case .animatesSpoilerTextCustomEmojis:
            settings.appearance.animatesSpoilerTextCustomEmojis = !(settings.appearance.animatesSpoilerTextCustomEmojis ?? true)
            return "→ \(settings.appearance.animatesSpoilerTextCustomEmojis ?? true)"
        case .animatesPollCustomEmojis:
            settings.appearance.animatesPollCustomEmojis = !(settings.appearance.animatesPollCustomEmojis ?? true)
            return "→ \(settings.appearance.animatesPollCustomEmojis ?? true)"
        case .animatesQuoteCustomEmojis:
            settings.appearance.animatesQuoteCustomEmojis = !(settings.appearance.animatesQuoteCustomEmojis ?? true)
            return "→ \(settings.appearance.animatesQuoteCustomEmojis ?? true)"
        case .animatesReactionCustomEmojis:
            settings.appearance.animatesReactionCustomEmojis = !(settings.appearance.animatesReactionCustomEmojis ?? true)
            return "→ \(settings.appearance.animatesReactionCustomEmojis ?? true)"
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

    /// 示す場所のある見本の行を、帯を重ねて描く。示す場所が見つからなければ、そのことを書いた画像にする。
    private static func render(settings: AppSettings, highlight: AppearanceHighlight?) -> UIImage {
        let preview = AppearancePreviewView(frame: CGRect(x: 0, y: 0, width: width, height: 6_000))
        let samples = AppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: Date(timeIntervalSince1970: 1_800_000_000))
        preview.apply(samples.configurations(colorScheme: .light, revision: 0), showsSeparators: settings.appearance.showsSeparators)
        preview.layoutIfNeeded()
        guard let highlight, let found = highlight.locate(in: preview.rowFrames()) else {
            return label("示す場所が見本にない", size: CGSize(width: width, height: 40))
        }
        let row = preview.rowViews[found.row]
        return UIGraphicsImageRenderer(bounds: row.bounds).image { context in
            UIColor.systemBackground.setFill()
            context.fill(row.bounds)
            row.layer.render(in: context.cgContext)
            // 部品は中を隠さないよう外側に枠を引き、間隔や余白のような場所は塗る。
            for rect in found.rects {
                var band = rect.insetBy(dx: min((rect.width - 2) / 2, 0), dy: min((rect.height - 2) / 2, 0))
                let encloses = found.style == .enclose
                if encloses {
                    band = band.insetBy(dx: -3, dy: -3)
                }
                UIColor.systemRed.withAlphaComponent(encloses ? 0.06 : 0.25).setFill()
                // fill(_:)は下の画素を置き換えるので、文字が隠れないよう重ねて塗る。
                context.fill(band, blendMode: .normal)
                UIColor.systemRed.setStroke()
                context.stroke(band)
            }
        }
    }

    private static func label(_ text: String, size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.systemYellow.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            (text as NSString).draw(at: CGPoint(x: 8, y: 8), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 16)])
        }
    }

    /// 組ごとに、題と、変える前と後の画像を左右に並べる。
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
