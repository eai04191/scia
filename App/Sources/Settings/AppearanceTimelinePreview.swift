import SciaCore
import SwiftUI
import UIKit

/// 「投稿の見た目」と「通知の見た目」のプレビュー。見本を並べたタイムライン（`TimelineViewController.appearancePreview`）を子に置く。
/// 区切り線、返信の線、光のようにタイムラインが決める見た目も、タイムラインと同じになる。決まりはdocs/appearance.mdの「プレビュー」にある。
final class AppearanceTimelinePreviewController: UIViewController {
    let timeline: TimelineViewController
    /// `fitRevision`が変わったときと幅が変わったときに、並べた見本の高さを渡す。値を変えて見本の高さが変わっても呼ばない。
    var onFitHeight: ((CGFloat) -> Void)?
    private var entries: [TimelineEntry] = []
    /// 前に並べたときの、高さを合わせ直すきっかけ。
    private var fitRevision: Int?
    /// 高さを渡した幅。nilなら、次に並べたときに渡す。
    private var fittedWidth: CGFloat?
    /// 見本に渡したプリセットのアクセントカラーと設定を、見本に当て続ける。ウィンドウと違うプリセット（プリセットを比較、プリセットを管理から開いた見た目）の見本も、そのプリセットの色で描くため。
    private var previewSettings: WindowSettings?

    init(timeline: TimelineViewController) {
        self.timeline = timeline
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(timeline)
        timeline.view.frame = view.bounds
        timeline.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(timeline.view)
        timeline.didMove(toParent: self)
        let previewSettings = WindowSettings(view: view)
        previewSettings.use(timeline.settings)
        self.previewSettings = previewSettings
    }

    /// 見本を並べる。触っている間だけ足した見本は、そこまでスクロールして見せる。
    /// - Parameter fitRevision: 高さを合わせ直すきっかけ。変わったときは、並べた見本の高さを`onFitHeight`で渡し直す。
    func apply(entries: [TimelineEntry], fitRevision: Int) {
        loadViewIfNeeded()
        if self.fitRevision != fitRevision {
            self.fitRevision = fitRevision
            // リセットや読み込みで値を変えた直後に合わせ直すので、変えた値で並べてから測る。
            timeline.applyPendingSettingsChange()
            fittedWidth = nil
            view.setNeedsLayout()
        }
        guard entries != self.entries else { return }
        let added = entries.filter { entry in !self.entries.contains { $0.id == entry.id } }
        let isFirst = self.entries.isEmpty
        self.entries = entries
        timeline.setEntries(entries, cause: .background)
        guard !isFirst else { return }
        switch added.first {
        case .status(let status)?: timeline.scrollToStatus(status.id, at: .top)
        case .notification(let notification)?:
            if let status = notification.status {
                timeline.scrollToStatus(status.id, at: .top)
            }
        default: break
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let onFitHeight, view.bounds.width > 0, fittedWidth != view.bounds.width else { return }
        fittedWidth = view.bounds.width
        timeline.view.layoutIfNeeded()
        timeline.collectionView.layoutIfNeeded()
        let height = timeline.collectionView.collectionViewLayout.collectionViewContentSize.height
        // 並べている最中にSwiftUIの状態を変えないよう、並べ終えてから渡す。
        DispatchQueue.main.async {
            onFitHeight(height)
        }
    }
}

struct AppearanceTimelinePreview: UIViewControllerRepresentable {
    let timeline: TimelineViewController
    let entries: [TimelineEntry]
    /// 見本を描くモード（ダークモードかライトモード）。片方のモードにしか効かない項目を触っている間だけ、端末のモードと違うものにする。
    var interfaceStyle: UIUserInterfaceStyle = .unspecified
    var fitRevision = 0
    let onFitHeight: (CGFloat) -> Void

    func makeUIViewController(context: Context) -> AppearanceTimelinePreviewController {
        AppearanceTimelinePreviewController(timeline: timeline)
    }

    func updateUIViewController(_ controller: AppearanceTimelinePreviewController, context: Context) {
        controller.onFitHeight = onFitHeight
        controller.timeline.overrideUserInterfaceStyle = interfaceStyle
        controller.apply(entries: entries, fitRevision: fitRevision)
    }
}

/// 見本が収まる高さにし、収まらなければ上限の高さの中でスクロールさせるプレビュー。
/// 高さは、画面に出たときと`fitRevision`が変わったときだけ合わせ直し、値を変えている間は変えない。
/// 変えると下の項目のリストが動き、スライダーなどの操作している部品が指の下から動いてしまうため。
struct FittedAppearancePreview: View {
    let timeline: TimelineViewController
    let entries: [TimelineEntry]
    var interfaceStyle: UIUserInterfaceStyle = .unspecified
    let heightLimit: CGFloat
    var fitRevision = 0
    @State private var height: CGFloat?
    /// 画面に出た回数。モーダルビューから戻ったときは、そこで変えた値で見本の高さが変わっているので、合わせ直す。
    @State private var appearances = 0

    var body: some View {
        var hasher = Hasher()
        hasher.combine(fitRevision)
        hasher.combine(appearances)
        return AppearanceTimelinePreview(timeline: timeline, entries: entries, interfaceStyle: interfaceStyle, fitRevision: hasher.finalize(), onFitHeight: fit)
            .frame(height: min(height ?? .infinity, heightLimit))
            .onAppear { appearances += 1 }
    }

    /// 最初の高さは、動かさずに合わせる。
    private func fit(_ newHeight: CGFloat) {
        guard height != nil else {
            height = newHeight
            return
        }
        withAnimation(.smooth) { height = newHeight }
    }
}

extension TimelineViewController {
    /// 見た目の設定のプレビューに置く、見本を並べるタイムライン。1つの画面に1つずつ置く。
    /// 設定の画面からはアプリ内のSafariを開けないので、見本のリンク（写真のクレジットなど）は、設定によらず既定のブラウザで開く。
    /// 見本のメンションやハッシュタグの行き先は実在しないので、開かない。
    /// 自分のフィルターに一致した自分の投稿の注記や、自分の投稿への通知を見せるため、見本の`myAccountID`のアカウントを自分として組む。
    static func appearancePreview(texts: Texts, filterContext: FilterResult.Context, myAccountID: String, tuning: TuningStore, settings: AppSettings) -> TimelineViewController {
        let timeline = TimelineViewController(texts: texts, settings: settings, refresh: {}, tuning: tuning)
        timeline.isAppearancePreview = true
        // 見本の絵文字のリアクションと「＋」を、ログインしているサーバーによらず出す。選択しても何もしない。
        timeline.capabilities.supportsEmojiReactions = true
        timeline.onAddEmojiReaction = { _ in }
        timeline.onOpenLink = { destination, _ in
            guard case .url(let url) = destination else { return }
            UIApplication.shared.open(url)
        }
        timeline.myAccountID = myAccountID
        timeline.filterWarnings = FilterWarnings(filtering: StatusFiltering(context: filterContext, myAccountID: myAccountID))
        return timeline
    }
}
