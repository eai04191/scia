import SciaCore
import UIKit

/// 行を出す前に、その行のアイコンを読み込んでおく。
///
/// アイコンは投稿の文字と違って別のURLから読むため、行を出してから読み始めると、出た時点では灰色で、届いてから画像に変わる。
/// 新着は挿入する前に、スクロールで出てくる行は画面に入る前に読み始め、出た時点で描けているようにする。
extension TimelineViewController {
    /// `entries`の行に描くアイコンの画像。行を描くときと同じ大きさで求める。
    func avatarKeys(for entries: some Sequence<TimelineEntry>) -> Set<AvatarImageKey> {
        var keys = Set<AvatarImageKey>()
        for entry in entries {
            switch entry {
            case .status(let status), .pinned(let status):
                keys.formUnion(avatarKeys(for: status))
            case .notification(let notification):
                keys.formUnion(avatarKeys(for: notification))
            case .account(let account):
                keys.formUnion(rowAvatarKeys(of: account))
            case .notificationRequest(let request):
                keys.formUnion(rowAvatarKeys(of: request.account))
            case .gap, .unreadable, .search:
                break
            }
        }
        return keys
    }

    /// 人のリストの行と保留中の通知の行に出す、その人のアイコン。
    private func rowAvatarKeys(of account: Account) -> Set<AvatarImageKey> {
        let content = avatarContent(of: account)
        guard let url = content.url else { return [] }
        return [AvatarView.key(url: url, animates: content.animates, side: settings.value(of: AppearanceCatalog.avatarSize), scale: traitCollection.displayScale)]
    }

    /// 投稿した人のアイコンと、ブーストなら名前の上の行に出すブーストした人のアイコン。
    func avatarKeys(for status: Status) -> [AvatarImageKey] {
        let scale = traitCollection.displayScale
        var keys: [AvatarImageKey] = []
        let shown = avatarContent(of: status.displayed.account)
        // アイコンを置かないレイアウトでは読まない。
        let parts = layout(for: status).parts
        if let url = shown.url, parts.contains(.avatar) {
            keys.append(AvatarView.key(url: url, animates: shown.animates, side: settings.value(of: AppearanceCatalog.avatarSize), scale: scale))
        }
        // ブーストした人のアイコンを置かないレイアウトでは読まない。新着の挿入は、ここで並べたアイコンを待つため。
        if status.reblog != nil, parts.contains(.boosterAvatar) {
            let booster = avatarContent(of: status.account)
            if let url = booster.url {
                keys.append(AvatarView.key(url: url, animates: booster.animates, side: settings.value(of: AppearanceCatalog.boosterAvatarSize), scale: scale))
            }
        }
        return keys
    }

    /// `entries`の行のアイコンを読み始める。待たずに戻る。前に読めなかったアイコンは読まない。
    func prefetchAvatars(for entries: some Sequence<TimelineEntry>) {
        avatarImages.prefetch(avatarKeys(for: entries))
    }

    /// `entries`が返す行のアイコンを読み込み終えるまで待つ。待っている間に`entries`の返す行が増えたら、増えた行のアイコンも待つ。
    /// `timeout`を過ぎたら、読み込み終えていなくても戻る。読めなかったアイコンは、再読み込みして待つことはしない。
    /// プリフェッチで前に読めなかったアイコンも待たない。
    func waitForAvatars(of entries: () -> [TimelineEntry], within timeout: Duration) async {
        let elapsed = stopwatch(on: avatarImages.clock)
        var requested = Set<AvatarImageKey>()
        while elapsed() < timeout {
            let keys = avatarKeys(for: entries()).subtracting(requested)
            guard !keys.isEmpty else { return }
            requested.formUnion(keys)
            await avatarImages.load(keys, within: timeout - elapsed())
        }
    }
}
