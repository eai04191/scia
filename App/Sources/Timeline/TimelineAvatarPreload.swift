import SciaCore
import UIKit

/// 行を出す前に、その行のアバターを読み込んでおく。
///
/// アバターは投稿の文字と違って別のURLから読むため、行を出してから読み始めると、出た時点では灰色で、届いてから画像に変わる。
/// 新着は挿入する前に、スクロールで出てくる行は画面に入る前に読み始め、出た時点で描けているようにする。
extension TimelineViewController {
    /// `entries`の行に描くアバターの画像。行を描くときと同じ大きさで求める。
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

    /// 人のリストの行と保留中の通知の行に出す、その人のアバター。
    private func rowAvatarKeys(of account: Account) -> Set<AvatarImageKey> {
        let content = avatarContent(of: account, appearance: renderValues.account.avatar)
        guard let url = content.url else { return [] }
        return [AvatarView.key(url: url, animates: content.animates, side: renderValues.account.avatarSize, scale: traitCollection.displayScale)]
    }

    /// 投稿した人のアバターと、ブーストなら投稿のコンテキストのアバター。
    func avatarKeys(for status: Status) -> [AvatarImageKey] {
        let scale = traitCollection.displayScale
        var keys: [AvatarImageKey] = []
        let shown = avatarContent(of: status.displayed.account, appearance: renderValues.post.avatar.avatar)
        // アバターを置かないレイアウトでは読まない。
        let parts = layout(for: status).parts
        if let url = shown.url, parts.contains(.avatar) {
            keys.append(AvatarView.key(url: url, animates: shown.animates, side: renderValues.post.avatar.size, scale: scale))
        }
        // 投稿のコンテキストのアバターを置かないレイアウトでは読まない。新着の挿入は、ここで並べたアバターを待つため。
        if status.reblog != nil, parts.contains(.contextAvatar) {
            let booster = avatarContent(of: status.account, appearance: renderValues.post.contextAvatar.avatar)
            if let url = booster.url {
                keys.append(AvatarView.key(url: url, animates: booster.animates, side: renderValues.post.contextAvatar.size, scale: scale))
            }
        }
        return keys
    }

    /// `entries`の行のアバターを読み始める。待たずに戻る。前に読めなかったアバターは読まない。
    func prefetchAvatars(for entries: some Sequence<TimelineEntry>) {
        avatarImages.prefetch(avatarKeys(for: entries))
    }

    /// `entries`が返す行のアバターを読み込み終えるまで待つ。待っている間に`entries`の返す行が増えたら、増えた行のアバターも待つ。
    /// `timeout`を過ぎたら、読み込み終えていなくても戻る。読めなかったアバターは、再読み込みして待つことはしない。
    /// 先読みで前に読めなかったアバターも待たない。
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
