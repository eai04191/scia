import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct PostRenderSettingsTests {
    @Test func textEndingsFollowLayoutEditsAndOverrides() throws {
        let settings = AppSettings.isolated()
        let cache = PostRenderSettings(settings: settings)
        var builder = PostContentBuilder(tuning: TuningStore(defaults: nil), renderSettings: cache, emojiImages: .offline, mediaImages: .offline, avatarImages: .offline)
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let custom = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            PostLayout.Child(.part(.name), lineLimit: LayoutLineLimit(threshold: 2, truncatedLines: 1, ending: .clip, fadeWidth: 7)),
            PostLayout.Child(.part(.body), lineLimit: LayoutLineLimit(threshold: 5, truncatedLines: 3, ending: .fade, fadeWidth: 19)),
        ])))
        for _ in 0..<2 {
            settings.postLayout = custom
            builder.layoutOverride = nil
            let changed = builder.configuration(for: status, base: .cell())
            #expect(changed.textEndings[.name] == .clip)
            #expect(changed.textFadeWidths[.name] == 7)
            #expect(changed.truncationEnding == .fade)
            #expect(changed.truncationFadeWidth == 19)
            for override in [custom.removing([.name]), custom, custom.removing([.name])] {
                builder.layoutOverride = override
                let rendered = builder.configuration(for: status, base: .cell())
                #expect(rendered.textEndings[.name] == override.lineLimit(of: .name).ending)
                #expect(rendered.truncationEnding == .fade)
            }
            builder.layoutOverride = nil
            settings.postLayout = .standard
            let restored = builder.configuration(for: status, base: .cell())
            #expect(restored.truncationEnding == PostLayout.standard.lineLimit(of: .body).ending)
            #expect(restored.textEndings[.name] == PostLayout.standard.lineLimit(of: .name).ending)
        }
    }

    @Test func bodyLayoutCacheFollowsEditsAndThreadFocus() throws {
        let settings = AppSettings.isolated()
        let cache = PostRenderSettings(settings: settings)
        let builder = PostContentBuilder(tuning: TuningStore(defaults: nil), renderSettings: cache, emojiImages: .offline, mediaImages: .offline, avatarImages: .offline)
        let controller = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        _ = cache.read()
        _ = controller.bodyTruncationRule(for: status)

        settings.postLayout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            PostLayout.Child(.part(.body), lineLimit: LayoutLineLimit(threshold: 7, truncatedLines: 3, ending: .ellipsis), inlineGap: .length(19), leadingInline: [.part(.translationMark)]),
            .part(.time),
        ])))
        #expect(controller.bodyTruncationRule(for: status) == BodyTruncation(threshold: 7, lines: 3))
        let renderer = builder.postBodyRenderer(of: status, isTranslating: true)
        #expect(renderer.marksTranslation)
        #expect(renderer.translationMarkGap == 19)

        settings.appearance.revealsAllPartsInThread = true
        controller.threadFocusID = status.id
        #expect(controller.bodyTruncationRule(for: status) == BodyTruncation(threshold: 32, lines: 15))
        controller.threadFocusID = nil

        settings.postLayout = settings.postLayout.removing([.body])
        #expect(controller.bodyTruncationRule(for: status) == nil)
        #expect(!builder.postBodyRenderer(of: status, isTranslating: true).marksTranslation)
    }

    private static func margins(_ settings: AppSettings) -> NSDirectionalEdgeInsets {
        PostRenderSettings.Values.margins(PostPartAppearance.Row(AppearanceSource(settings: settings)))
    }

    @Test func reusesValuesUntilSettingsChange() {
        let settings = AppSettings.isolated()
        let cache = PostRenderSettings(settings: settings)
        let first = cache.read()
        #expect(first === cache.read())

        settings.setValue(3, for: AppearanceTexts.body.size)
        settings.setValue(5, for: AppearanceTexts.body.size)
        let changed = cache.read()
        #expect(changed !== first)
        #expect(changed.post.body.text.size == 5)
        #expect(changed.typography == PostTypography(settings: settings))
        #expect(changed === cache.read())

        settings.appearance.showsSeparators.toggle()
        #expect(cache.read().post.row.showsSeparators == settings.appearance.showsSeparators)
        #expect(cache.read() !== changed)
        let beforeLayout = cache.read()
        settings.removeFromLayout(.avatar)
        #expect(cache.read().layout == settings.postLayout)
        #expect(cache.read() !== beforeLayout)
        settings.setValue(8, for: AppearanceCatalog.rowPaddingTop)
        #expect(cache.read().rowMargins == Self.margins(settings))
        settings.reset([AppearanceTexts.body.size, AppearanceCatalog.rowPaddingTop])
        #expect(cache.read().typography == PostTypography(settings: settings))
        #expect(cache.read().rowMargins == Self.margins(settings))
    }

    @Test func followsParentEditsDeletionAndShortcutSelection() throws {
        let app = AppSettings.isolated()
        var parent = PresetID.builtIn(.standard)
        var child = parent
        try app.store.tryUpdateLibrary { library throws(PresetError) in
            parent = try library.create(parent: .builtIn(.standard), name: "親")
            child = try library.create(parent: parent, name: "子")
            try library.select(child, for: .account("one@example.com"))
        }
        let settings = app.forAccount("one@example.com")
        let cache = PostRenderSettings(settings: settings)
        let preview = PostRenderSettings(settings: settings.editing(child))
        let other = PostRenderSettings(settings: app.forAccount("two@example.com"))
        let otherTypography = other.read().typography
        _ = cache.read()
        _ = preview.read()
        app.editing(parent).setValue(6, for: AppearanceTexts.body.size)
        #expect(cache.read().post.body.text.size == 6)
        #expect(preview.read().typography == cache.read().typography)
        #expect(other.read().typography == otherTypography)

        try app.store.tryUpdateLibrary { library throws(PresetError) in try library.delete(parent) }
        #expect(cache.read().typography == PostTypography(settings: settings))
        settings.reset([AppearanceTexts.body.size])
        #expect(cache.read().typography == PostTypography(settings: settings))
        #expect(preview.read().typography == cache.read().typography)

        try app.store.applyShortcut(selecting: .builtIn(.compact), for: .account("one@example.com"), signedInAccounts: ["one@example.com", "two@example.com"])
        #expect(cache.read().post.row.showsSeparators == settings.appearance.showsSeparators)
        #expect(cache.read().typography == PostTypography(settings: settings))
        #expect(preview.read().typography == PostTypography(settings: settings.editing(child)))
        #expect(other.read().typography == otherTypography)
    }

    @Test func retainedBuilderReadsCurrentValuesAndHonorsAppearanceOverride() throws {
        let settings = AppSettings.isolated()
        let cache = PostRenderSettings(settings: settings)
        var builder = PostContentBuilder(tuning: TuningStore(defaults: nil), renderSettings: cache, emojiImages: .offline, mediaImages: .offline, avatarImages: .offline)
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let before = builder.configuration(for: status, base: .cell())
        settings.setValue(6, for: AppearanceTexts.body.size)
        let after = builder.configuration(for: status, base: .cell())
        #expect(!before.body.isEqual(to: after.body))
        #expect(after.metrics.nameFont == PostTypography(settings: settings).font(.namePrimary))

        builder.layoutOverride = settings.postLayout.removing([.avatar])
        let hidden = builder.configuration(for: status, base: .cell())
        #expect(hidden.metrics.avatarSize == 0)
        #expect(hidden.metrics.avatarSpacing == 0)
        #expect(hidden.avatar == nil)
    }

    @Test func cachedTypographyStillScalesWithDynamicType() {
        let cache = PostRenderSettings(settings: .isolated())
        let values = cache.read()
        let standard = values.typography.font(.body, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        let larger = values.typography.font(.body, compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraLarge))
        #expect(larger.pointSize > standard.pointSize)
        #expect(values === cache.read())
    }

    @Test func shownLayoutsKeepVisibilityStatesSeparateAndFollowSettingsChanges() {
        let settings = AppSettings.isolated()
        settings.postLayout = .standard
        let cache = PostRenderSettings(settings: settings)
        for layout in [PostLayout.standard, PostLayout.standard.removing([.body])] {
            settings.postLayout = layout
            for spoilerOpened in [false, true, false] {
                for actionBarOpened in [false, true, false] {
                    let actual = cache.read().shownLayout(spoilerOpened: spoilerOpened, actionBarOpened: actionBarOpened)
                    #expect(actual == layout.showing(spoilerOpened: spoilerOpened, actionBarOpened: actionBarOpened))
                }
            }
        }
    }
}
