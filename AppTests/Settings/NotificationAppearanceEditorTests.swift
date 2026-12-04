import SciaCore
import SciaTesting
import SwiftUI
import Testing
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct NotificationAppearanceEditorTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func layOutPreview(_ settings: AppSettings, height: CGFloat = 4_000, groups: Set<AppearanceGroup.ID>? = nil) -> AppearancePreviewView {
        let preview = AppearancePreviewView(frame: CGRect(x: 0, y: 0, width: 402, height: height))
        let samples = NotificationAppearanceSamples(settings: settings, tuning: TuningStore(defaults: nil), now: now)
        preview.apply(Self.previewConfigurations(samples, groups: groups))
        preview.layoutIfNeeded()
        return preview
    }

    private static func previewConfigurations(_ samples: NotificationAppearanceSamples, groups: Set<AppearanceGroup.ID>? = nil) -> [any AppearancePreviewConfiguration] {
        samples.configurations(groups: groups).compactMap { $0 as? any AppearancePreviewConfiguration }
    }

    /// 種類のアイコンだけを大きくしても、アイコンは行の上の余白の内側に収まり、行の上へはみ出さない。
    @Test func largeSymbolStaysInsideRowMargin() throws {
        let settings = AppSettings.isolated()
        settings.setValue(30, for: NotificationAppearanceCatalog.symbolText)
        let rows = layOutPreview(settings).rowFrames()
        let top = settings.rowMargins.top
        let symbols = rows.flatMap { ($0[.notificationSymbol] ?? []) + ($0[.contextSymbol] ?? []) }
        try #require(!symbols.isEmpty)
        for symbol in symbols {
            #expect(symbol.minY >= top - 0.5, "アイコンの上端\(symbol.minY)が、行の上の余白\(top)より上にあります")
        }
    }

    /// プレビューのサンプルだけで、どの項目もハイライト位置を示せる。
    @Test func samplesShowEveryItem() throws {
        let rows = layOutPreview(.isolated()).rowFrames()
        for item in NotificationAppearanceCatalog.values {
            let highlight = try #require(AppearanceHighlight(item), "\(item.id)に示す場所がありません")
            #expect(highlight.locate(in: rows) != nil, "\(item.id)のハイライト位置がサンプルにありません")
        }
        for choice in NotificationAppearancePage.all.flatMap(\.choices) {
            #expect(AppearanceHighlight(choice)?.locate(in: rows) != nil, "\(choice)のハイライト位置がサンプルにありません")
        }
    }

    /// グループ画面のサンプルで、その分類のどの項目も、操作中はハイライト位置を示せる。
    @Test(arguments: NotificationAppearanceCatalog.groups.map(\.id))
    func groupSamplesShowTheirItems(group: AppearanceGroup.ID) throws {
        let values = try #require(NotificationAppearanceCatalog.groups.first { $0.id == group }).values
        for item in values {
            let highlight = try #require(AppearanceHighlight(item), "\(item.id)に示す場所がありません")
            let rows = layOutPreview(.isolated(), groups: [group]).rowFrames()
            #expect(highlight.locate(in: rows) != nil, "\(item.id)のハイライト位置が\(group)のサンプルにありません")
        }
    }

    /// デフォルト設定では、どのグループ画面のサンプルもプレビュー領域に収まる。
    /// 上限の高さは、幅402ptのiPhone 17 Proでグループ画面のプレビュー上限（画面高の42%）が約300ptになるのに合わせている。
    @Test(arguments: NotificationAppearanceCatalog.groups.map(\.id))
    func groupSamplesFitPreview(group: AppearanceGroup.ID) {
        let preview = layOutPreview(.isolated(), height: 400, groups: [group])
        #expect(preview.contentHeight <= 300, "\(group)のサンプルの高さが\(preview.contentHeight)ptあります")
    }

    /// どのグループも開いていなければ、サンプルは1件だけにする。
    @Test func closedGroupsShowOneSample() {
        let samples = NotificationAppearanceSamples(settings: .isolated(), tuning: TuningStore(defaults: nil), now: now)
        #expect(samples.configurations(groups: []).count == 1)
    }

    /// サンプルの通知で選択できるのはリンクだけにし、誰が何をしたかの行、アバター、サムネイル、注意書きの開閉などは選択できない。
    @Test func samplesKeepOnlyLinks() throws {
        let samples = NotificationAppearanceSamples(settings: .isolated(), tuning: TuningStore(defaults: nil), now: now)
        let configurations = samples.configurations()
        for case let notification as NotificationContentConfiguration in configurations {
            #expect(notification.onOpenAccount == nil && notification.accountTarget == nil)
            #expect(notification.onOpenGroupAccount == nil && notification.onOpenGroupAccounts == nil && notification.groupAccountTargets.isEmpty)
            #expect(notification.onSelectMedia == nil && notification.onRevealMedia == nil && notification.onToggleSpoiler == nil)
        }
        let quoted = try #require(configurations.lazy.compactMap { $0 as? NotificationContentConfiguration }.first { $0.bodyKind == .quotedPost })
        #expect(quoted.onOpenLink != nil)
        let mention = try #require(configurations.lazy.compactMap { $0 as? PostContentConfiguration }.first)
        #expect(mention.onOpenContextAccount == nil && mention.contextTarget == nil && mention.onOpenAccount == nil)
    }

    /// 間隔を示すハイライトバーの太さは、その項目の値と同じになる。バーがラベルのフレームから測られていると、文字の上下の余白の分だけずれる。
    @Test(arguments: NotificationAppearanceCatalog.values.filter { $0.unit == .point })
    func gapBandMatchesValue(item: AppearanceValue) throws {
        // ハイライト位置は描画時に参照された箇所から求めるため、メインアクター上で計算してから間隔を示す項目に絞る。
        guard AppearanceHighlight(item)?.measuresNotificationGap == true else { return }
        let settings = AppSettings.isolated()
        let value = item.defaultValue + 3
        settings.setValue(value, for: item)
        let rows = layOutPreview(settings).rowFrames()
        let found = try #require(AppearanceHighlight(item)?.locate(in: rows), "\(item.id)のハイライト位置がサンプルにありません")
        for rect in found.rects {
            let thickness = min(rect.width, rect.height)
            #expect(abs(thickness - value) <= 1, "\(item.id)のバーの太さが\(thickness)で、設定値\(value)と異なります")
        }
    }

    /// デフォルト値と範囲の両端で、サンプルを並べてクラッシュせず、どの項目のハイライト位置を探してもクラッシュしない。
    /// - Parameter extreme: 全項目を最小にするならfalse、最大にするならtrue、デフォルト値のままならnil。
    @Test(arguments: [nil, false, true] as [Bool?])
    func extremesShowEveryItem(extreme: Bool?) throws {
        let settings = AppSettings.isolated()
        if let atMaximum = extreme {
            for item in NotificationAppearanceCatalog.values {
                settings.setValue(atMaximum ? item.range.upperBound : item.range.lowerBound, for: item)
            }
        }
        let rows = layOutPreview(settings, height: 400).rowFrames()
        for item in NotificationAppearanceCatalog.values {
            _ = AppearanceHighlight(item)?.locate(in: rows)
        }
    }

    /// アバターやサムネイルのサイズを0にしても、要素間の間隔を示す項目はハイライト位置を示せる。
    @Test(arguments: [
        (NotificationAppearanceCatalog.groupAvatarSize, NotificationAppearanceCatalog.groupAvatarSpacing),
        (NotificationAppearanceCatalog.quotedThumbnailSize, NotificationAppearanceCatalog.quotedThumbnailSpacing),
    ])
    func gapsShowWithZeroSize(size: AppearanceValue, gap: AppearanceValue) throws {
        let settings = AppSettings.isolated()
        settings.setValue(0, for: size)
        let found = try #require(AppearanceHighlight(gap)?.locate(in: layOutPreview(settings).rowFrames()), "\(gap.id)のハイライト位置がサンプルにありません")
        #expect(!found.rects.isEmpty, "\(gap.id)のバーがありません")
    }

    /// サンプルは通知のレイアウトパターンを一通り含み、メンションは投稿行として描画する。
    @Test func samplesCoverEveryLayout() {
        let samples = NotificationAppearanceSamples(settings: .isolated(), tuning: TuningStore(defaults: nil), now: now)
        let configurations = samples.configurations()
        #expect(configurations.contains { ($0 as? NotificationContentConfiguration)?.groupAvatars.isEmpty == false })
        #expect(configurations.contains { ($0 as? NotificationContentConfiguration)?.bodyKind == .quotedPost })
        #expect(configurations.contains { ($0 as? NotificationContentConfiguration)?.bodyKind == .account })
        #expect(configurations.contains { $0 is PostContentConfiguration })
    }
}

private extension AppearanceHighlight {
    /// 間隔を示すか。コンポーネントそのものを示すものは、太さが値と一致しないので除く。
    var measuresNotificationGap: Bool {
        switch self {
        case .verticalGap, .horizontalGap: true
        case .part(let part): [.groupAvatarGaps, .quotedThumbnailGaps, .notificationHeaderAvatarGap].contains(part)
        case .firstOf(let candidates): candidates.first?.measuresNotificationGap ?? false
        case .firstPart, .union: false
        }
    }
}
