import SciaCore
import UIKit

/// 投稿を並べるリストの見た目。投稿の中身（`PostContentBuilder`）の外で、リストが受け持つ分を持つ。
/// 区切り線の引き方と、再描画の要る設定の変化を決める。セルは`TimelineCell`を使う。
/// 並べる画面は、投稿と違う行（返信でつながった行、検索の見出しなど）のことだけを渡す。
@MainActor
final class PostListStyle {
    let settings: AppSettings
    let renderSettings: PostRenderSettings
    private let tuning: TuningStore
    private let network: NetworkConditionsMonitor

    /// 設定、チューニング、回線の状態が変わって、並べた行の再描画が要るとき。行の中身の再描画と、区切り線の引き直し（`invalidateLayout`）は、呼ばれた画面が行う。
    /// 溜めている間は呼ばず、溜めるのをやめたときに1回だけ呼ぶ。
    var onRedrawNeeded: () -> Void = {}
    /// リストが見えているか。見えていない間は再描画せずに溜め、見えたときに画面が`applyHeldChange`を呼んで1回だけ再描画する。
    /// 設定の+−を操作するたびに、見えないリストのすべての行を組み直すと、操作してから数字が変わるまでが遅れるため。
    var isShown: () -> Bool = { true }
    /// 設定の画面が手前にある間は、設定やチューニングが変わっても再描画せずに溜める。画面を閉じて外したときに、溜めた変更を1回で再描画する。
    /// 設定の画面のシートはリストをほぼ覆うので、上の端に見えているリストは、閉じるまで前の見た目のまま残る。
    var holdsChanges = false {
        didSet {
            guard !holdsChanges, oldValue else { return }
            applyHeldChange()
        }
    }
    /// 見えていない間か、`holdsChanges`の間に、設定やチューニングが変わった。
    private(set) var hasHeldChange = false
    /// 値が変わってから、まだ`redrawPendingChange`を通っていない。
    private var hasPendingChange = false

    init(settings: AppSettings, tuning: TuningStore, network: NetworkConditionsMonitor) {
        self.settings = settings
        renderSettings = PostRenderSettings(settings: settings)
        self.tuning = tuning
        self.network = network
    }

    /// 区切り線。行と行のあいだにだけ引き、1件目の上と最後の行の下には引かない。区切り線を出さない設定では引かない。決まりはdocs/post-header-layout.mdの「区切り線」にある。
    /// - Parameters:
    ///   - leading: 線を引き始める、行の左端からの長さ。nilなら投稿の行として、本文の左端から引く。
    ///   - joinsNext: 下の行と線でつながっている行。1つの会話として見せるため、下の区切り線を出さない。
    func separator(_ base: UIListSeparatorConfiguration, isFirst: Bool, isLast: Bool, leading: CGFloat? = nil, joinsNext: Bool = false) -> UIListSeparatorConfiguration {
        var separator = base
        let values = renderSettings.read()
        guard values.post.row.showsSeparators else {
            separator.topSeparatorVisibility = .hidden
            separator.bottomSeparatorVisibility = .hidden
            return separator
        }
        if isFirst {
            separator.topSeparatorVisibility = .hidden
        }
        if isLast || joinsNext {
            separator.bottomSeparatorVisibility = .hidden
        }
        let insets = NSDirectionalEdgeInsets(top: 0, leading: leading ?? values.postSeparatorLeading, bottom: 0, trailing: 0)
        separator.topSeparatorInsets = insets
        separator.bottomSeparatorInsets = insets
        return separator
    }

    /// 行の見た目を変える値を見張り、変わるたびに、溜めていなければ`onRedrawNeeded`を呼ぶ。
    /// サムネイルは、低データモードを抜けたときなどに、表示中のものも読む画像を選び直す。
    func observeRedrawNeeds() {
        withObservationTracking {
            _ = settings.appearanceValues
            _ = tuning.value(of: TuningCatalog.mediaThumbnailUpscaleTolerance)
            _ = settings.expandsXPosts
            _ = tuning.value(of: TuningCatalog.reactionGlowMixesInOKLab)
            _ = tuning.value(of: TuningCatalog.reactionGlowIconRiseDelay)
            _ = tuning.value(of: TuningCatalog.reactionGlowHDRExposure)
            _ = tuning.value(of: TuningCatalog.reactionGlowLightIntensity)
            _ = tuning.value(of: TuningCatalog.reactionGlowLightBloomIntensityRatio)
            _ = tuning.value(of: TuningCatalog.reactionGlowDarkGlowHDRExposure)
            _ = network.usePolicy(settings: settings)
            _ = settings.ignoresUselessAltText
            _ = settings.appearance
            _ = settings.postLayout
            _ = settings.notificationLayout
            _ = settings.quoteLayout
            _ = settings.postActionBarLayout
            // アニメーションを再生するかは、選ぶまでサーバーの値に従うため、読めた値が変わったときも再描画する。
            _ = settings.serverAutoplaysAnimations
            // メディアの表示も、選ぶまでサーバーの値に従う。値は読まず、変わったら描き直すために見張るだけ。
            // scialint:disable:next appearance_read_outside_reads
            _ = settings.mediaDisplay
            _ = settings.accentColor.underlinesLinks
            _ = settings.customEmojiDisplays
            settings.userDisplays.observeChanges()
        } onChange: { [weak self] in
            // 見張る値はどれもメインアクターで変わり、onChangeは変わったその場で呼ばれる。
            MainActor.assumeIsolated { self?.hasPendingChange = true }
            Task(.withoutRequests) { @MainActor in
                guard let self else { return }
                self.observeRedrawNeeds()
                self.redrawPendingChange()
            }
        }
    }

    /// 変わったのにまだ描き直していない値があれば、いま描き直す（溜めている間は溜める）。
    /// 描き直しは値が変わったあとの`Task`で走るので、変えた直後に並べた結果を測る画面（見た目のプレビュー）が、測る前に呼ぶ。
    func redrawPendingChange() {
        guard hasPendingChange else { return }
        hasPendingChange = false
        guard !holdsChanges, isShown() else {
            hasHeldChange = true
            return
        }
        onRedrawNeeded()
    }

    /// 溜めた変更があれば再描画する。リストが見えたときに画面が呼ぶ。
    func applyHeldChange() {
        guard hasHeldChange, !holdsChanges, isShown() else { return }
        hasHeldChange = false
        onRedrawNeeded()
    }
}
