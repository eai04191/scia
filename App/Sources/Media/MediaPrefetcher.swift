import Foundation
import SciaCore
import UIKit

/// タイムラインのスクロールが止まったときに画面に出ている画像を、ビューアで開く元の画像で1つずつプリフェッチする（docs/image-loading.mdの「ビューアで開く画像のプリフェッチ」）。
/// セッションごとに1つ持ち、そのセッションのどのタイムラインから渡されても同時には1つしか読まない。送るかは、読み始めるたびに回線と設定（`NetworkUsePolicy.prefetch`）で決める。
/// 設定の「投稿元から自動で読み込む」がオンなら、画面に出ている自分のサーバーにない添付ファイルも問い合わせ、開ける先が分かったら記録する（docs/unfetched-media.md）。
/// 記録するとタイルが再描画し、画像ならプリフェッチにも入れる。
@MainActor
final class MediaPrefetcher {
    private let queue: PrefetchQueue<MediaPrefetch.Item>
    private let preresolver: UnfetchedMediaPreresolver
    private let memory: UnfetchedMediaMemory
    private let settings: AppSettings
    private var groups: [(attachments: [MediaAttachment], originServer: String?)] = []
    private var generation = 0

    /// - Parameter scope: 読み込み処理の所有者。セッションの所有者を渡し、ログアウトしたら止める。
    init(
        scope: TaskScope,
        store: MediaImageStore<UIImage>,
        network: NetworkConditionsMonitor,
        settings: AppSettings,
        resolver: UnfetchedMediaResolver = AppDependencies.unfetchedMedia,
        memory: UnfetchedMediaMemory = AppDependencies.unfetchedMediaMemory
    ) {
        queue = PrefetchQueue(scope: scope, purpose: .prefetch) { [weak network, weak settings] item in
            guard let network, let settings, let purpose = network.usePolicy(settings: settings).prefetch else { return }
            await ResponseLimit.$imageOverride.withValue(item.readLimit) {
                await store.prefetchOriginal(item.url, purpose: purpose)
            }
        }
        preresolver = UnfetchedMediaPreresolver(resolver: resolver, memory: memory, scope: scope, clock: AppDependencies.clock)
        self.memory = memory
        self.settings = settings
    }

    /// プリフェッチする画像を差し替える。並びから外れた画像の読み込みは止める。空なら、読んでいる途中のものも止める。
    /// - Parameter groups: 投稿ごとの添付ファイルと、その投稿者のハンドルのサーバー。
    func prefetch(_ groups: [(attachments: [MediaAttachment], originServer: String?)]) {
        self.groups = groups
        generation += 1
        update(generation: generation)
    }

    /// 設定を切り替えたときと、問い合わせで開ける先が分かったときにも並べ直す。オフにしたら、待っている問い合わせも止める。
    /// 購読は差し替えるたびに作るので、最後に作ったものだけが並べ直す。
    private func update(generation: Int) {
        guard generation == self.generation else { return }
        let (asksOrigin, items) = withObservationTracking {
            let asksOrigin = settings.loadsUnfetchedMediaFromOrigin
            return (asksOrigin, MediaPrefetch.items(of: groups.flatMap(\.attachments), memory: memory, asksOrigin: asksOrigin))
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in self?.update(generation: generation) }
        }
        preresolver.replace(with: asksOrigin ? groups.flatMap { group in
            group.attachments.map { UnfetchedMediaPreresolver.Request(attachment: $0, originServerName: group.originServer) }
        } : [])
        queue.replace(with: items)
    }
}
