import Foundation


/// チップの列に出たままになっているアプリ内通知を、出た順に持つ。チップは1枚にするため、`chipNotice`で1件を選んで出す。
/// 決まりはdocs/notices.mdの「チップ」にある。
public struct PersistentNotices {
    /// アプリ内通知の発生元。発生元ごとに1件だけ持つ。
    public enum Slot: CaseIterable {
        /// 前に出ている画面の中だけで意味のあるもの。投稿欄から開いたビューアの、アップロードや代替テキストの送信の状態など。
        case screen
        /// 共有や保存のためにダウンロードしている途中。ビューアを閉じても続くため、アプリ全体のもの。
        case download
        /// リンクのメニューの「プロフィールとして開く」で、リンク先を探している途中。見つかると別の画面に移るため、アプリ全体のもの。
        case profileLookup
        /// 選択しても応答が届くまで画面が変わらない操作で、読むのが長引いている。IDで開くスレッド、編集や再投稿の元の本文など。画面遷移しても続くため、アプリ全体のもの。
        case slowFetch
        /// 投稿の削除の応答が長引いている。読むのを待つ操作と同時に進むことがあるため、別に持つ。
        case slowDeletion
        /// まとめてブーストの途中。選んだタイムラインを離れても続くため、アプリ全体のもの。
        case batchReblog
        /// まとめて共有するメディアをダウンロードしている途中。まとめてブーストと同時に進むことがあるため、別に持つ。
        case batchShare
        #if DEBUG
        /// `scia-debug://notice/progress`で出す、確かめるための処理中。アプリ全体のもの。
        case debug
        #endif
    }

    private var entries: [(slot: Slot, notice: Notice)] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    /// 持っているアプリ内通知のid。出た順。
    public var ids: [String] { entries.map(\.notice.id) }

    public func notice(in slot: Slot) -> Notice? {
        entries.first { $0.slot == slot }?.notice
    }

    /// `slot`のアプリ内通知を置き換える。nilなら外す。同じアプリ内通知（同じid）の書き換えなら、出た順の位置を保つ。
    public mutating func set(_ notice: Notice?, in slot: Slot) {
        if let index = entries.firstIndex(where: { $0.slot == slot }) {
            if let notice, entries[index].notice.id == notice.id {
                entries[index].notice = notice
                return
            }
            entries.remove(at: index)
        }
        if let notice {
            entries.append((slot, notice))
        }
    }

    /// チップに出す1件の発生元。なければnil。
    public var chosenSlot: Slot? {
        guard let (chosen, _) = PersistentNoticeChoice.choose(entries.map(\.notice), isFailure: { $0.kind == .failure }) else { return nil }
        return entries.first { $0.notice.id == chosen.id }?.slot
    }

    /// チップに出す1件。失敗を優先し、次に処理の途中、その中では新しいものを選ぶ。
    /// 2件以上なら残りの件数を、選んだアプリ内通知が添えていた件数に足して添え、選択すると`showAll`で「操作の状況」の画面を開く。
    /// - Parameter showAll: nilなら「操作の状況」を開けないので、選んだアプリ内通知の続きを出す。
    public func chipNotice(showAll: (@MainActor () -> Void)?) -> Notice? {
        guard let (chosen, others) = PersistentNoticeChoice.choose(entries.map(\.notice), isFailure: { $0.kind == .failure }) else { return nil }
        var notice = chosen
        notice.additionalCount += others
        if others > 0, let showAll {
            notice.action = .disclosure(hint: String(localized: "操作の状況を開きます。", bundle: .module), handler: showAll)
        }
        return notice
    }
}
