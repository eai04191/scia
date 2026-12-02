import Observation
import SciaCore
import TextKit2Label
import UIKit

/// リストごとに、投稿の描画に使う設定を解決して保持する。行の生成時には購読を作り直さない。
@MainActor
final class PostRenderSettings {
    let settings: AppSettings
    private var cached: Values?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func read() -> Values {
        if let cached { return cached }
        let values = withObservationTracking {
            Values(settings: settings)
        } onChange: { [weak self] in
            // AppSettingsはMainActorで変更する。通知はwillSetなので、この中では古い値を再読み込みせず、次の読み取りで解決する。
            MainActor.assumeIsolated { self?.cached = nil }
        }
        cached = values
        return values
    }

    /// Dynamic Typeの変更は、フォントを作るときのtraitで反映する。
    @MainActor
    final class Values {
        /// 投稿の行の部品ごとの、読む外観の項目（docs/appearance.mdの「設定の画面の作り方」）。
        let post: PostRowAppearance
        let nameLayouts = TextLayoutCache(totalCostLimit: 384 * 1024)
        /// 引用のカードの部品ごとの、読む外観の項目。
        let quote: QuoteRowAppearance
        /// 通知の行の部品ごとの、読む外観の項目。
        let notification: NotificationRowAppearance
        /// 人の行の、読む外観の項目。
        let account: AccountRowAppearance
        /// 投稿の外にも効く項目（メニューの絵文字など）。
        let global: GlobalAppearance
        /// 投稿の行のレイアウト（docs/post-layout.md）。
        let layout: PostLayout
        let bodyLineLimit: LayoutLineLimit
        let bodyInlineItem: InlineItem<PostLayoutPart>?
        /// レイアウトの間隔の段の長さ。
        let spacing: [SpacingScale.Level: Double]
        let typography: PostTypography
        let rowMargins: NSDirectionalEdgeInsets
        private var shownLayouts: [PostLayout?] = Array(repeating: nil, count: 4)
        struct LineLimits {
            let body: LayoutLineLimit
            let otherText: [PostLayoutPart: LayoutLineLimit]

            init(layout: PostLayout) {
                body = layout.lineLimit(of: .body)
                otherText = Dictionary(uniqueKeysWithValues: PostLayoutPart.textParts.subtracting([.body]).map { ($0, layout.lineLimit(of: $0)) })
            }
        }

        private let baseLineLimits: LineLimits
        private var overrideLineLimits: (layout: PostLayout, limits: LineLimits)?

        func lineLimits(for layout: PostLayout) -> LineLimits {
            if layout == self.layout { return baseLineLimits }
            if let cached = overrideLineLimits, cached.layout == layout { return cached.limits }
            let limits = LineLimits(layout: layout)
            overrideLineLimits = (layout, limits)
            return limits
        }

        func shownLayout(spoilerOpened: Bool, actionBarOpened: Bool) -> PostLayout {
            let index = (spoilerOpened ? 2 : 0) + (actionBarOpened ? 1 : 0)
            if let cached = shownLayouts[index] { return cached }
            let shown = layout.showing(spoilerOpened: spoilerOpened, actionBarOpened: actionBarOpened)
            shownLayouts[index] = shown
            return shown
        }

        fileprivate init(settings: AppSettings) {
            let source = AppearanceSource(settings: settings)
            post = PostRowAppearance(source)
            quote = QuoteRowAppearance(source)
            notification = NotificationRowAppearance(source)
            account = AccountRowAppearance(source)
            global = GlobalAppearance(source)
            layout = settings.postLayout
            baseLineLimits = LineLimits(layout: layout)
            bodyLineLimit = baseLineLimits.body
            let spacing = Dictionary(uniqueKeysWithValues: SpacingScale.Level.allCases.map { ($0, settings.layoutSpacing($0)) })
            self.spacing = spacing
            bodyInlineItem = layout.child(of: .body).flatMap { child in
                InlineItem(child, spacing: { CGFloat(spacing[$0] ?? $0.value()) })
            }
            typography = PostTypography(post: post, quote: quote, notification: notification)
            rowMargins = Self.margins(post.row)
        }
    }
}
