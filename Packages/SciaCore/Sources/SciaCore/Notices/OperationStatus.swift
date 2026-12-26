public import Foundation
public import Observation

/// 「操作の状況」に並べる、進行中の処理と最近の失敗。出方の決まりはdocs/notices.mdの「操作の状況」にある。セッションごとに1つ持つ。
///
/// 進行中の処理はメモリだけに持ち、最近の失敗は`OperationFailureStore`でアカウントごとに保存する。ログには書かない。どの投稿の失敗かを持つため、IDを伏せた「接続の状態」の記録とは分ける。
@MainActor
@Observable
public final class OperationStatus {
    /// 行が結び付いた投稿。その行から投稿を開くために持つ。IDはどちらも、今のアカウントのサーバーのもの。
    /// 選んでいるタブのいちばん手前のタイムラインに`statusID`か`displayedID`の行があればそこへ動かし、なければ`displayedID`のスレッドをそのタブに開く。
    /// アラートや書きかけの画面を残していてタブが隠れていれば、スレッドの代わりに`url`をブラウザで開く。
    public struct Subject: Sendable, Equatable, Codable {
        /// 操作した要素のID。ブーストならブーストのID。
        public let statusID: Status.ID
        /// 中身の投稿のID。ブーストなら元の投稿のID。
        public let displayedID: Status.ID
        /// 中身の投稿のページ。サーバーが返さなければnil。
        public let url: URL?
        /// 投稿した人の`acct`。今のアカウントのサーバーから見たもの。これを残す前に保存した失敗では、nil。
        public let acct: String?
        /// 投稿した人の、サーバーにある名前。画面には`authorName(in:)`を出す。
        public let authorName: String
        /// 本文を1行にしたもの。注意書きつきの投稿は、タイムラインと同じく注意書きだけにする。
        /// 「操作の状況」の行では画像を描かないため、名前と本文のカスタム絵文字は省く。
        public let excerpt: String

        public init(statusID: Status.ID, displayedID: Status.ID, url: URL?, acct: String?, authorName: String, excerpt: String) {
            self.statusID = statusID
            self.displayedID = displayedID
            self.url = url
            self.acct = acct
            self.authorName = authorName
            self.excerpt = excerpt
        }

        public init(_ status: Status) {
            let displayed = status.displayed
            let text = displayed.spoilerText.isEmpty
                ? MastodonHTMLParser(mentions: displayed.mentions, tags: displayed.tags, emojis: displayed.emojis).parse(displayed.content)
                : RichText.plain(displayed.spoilerText, emojis: displayed.emojis)
            let name = Self.textWithoutEmojis(RichText.plain(displayed.account.displayName, emojis: displayed.account.emojis))
            self.init(
                statusID: status.id,
                displayedID: displayed.id,
                url: displayed.url,
                acct: displayed.account.acct,
                authorName: name.isEmpty ? displayed.account.acct : name,
                excerpt: Self.textWithoutEmojis(text)
            )
        }

        /// 行に出す、投稿した人の名前。「表示をカスタマイズ」で変えていれば、変えた名前。
        /// - Parameter settings: 今のアカウントの設定。
        @MainActor
        public func authorName(in settings: AppSettings) -> String {
            guard let key = acct.flatMap(settings.userDisplayKey(acct:)) else { return authorName }
            return settings.userDisplays.rules[key]?.name ?? authorName
        }

        /// カスタム絵文字を省き、段落と改行を空白でつないだ1行の文字。
        private static func textWithoutEmojis(_ text: RichText) -> String {
            let words = text.blocks.map { block in
                (block.listMarker ?? "") + block.inlines.map { inline in
                    switch inline {
                    case .text(let text, _), .link(let text, _, _, _): text
                    case .emoji: ""
                    case .lineBreak: " "
                    }
                }.joined()
            }
            return words.joined(separator: " ")
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
        }
    }

    public struct Failure: Sendable, Identifiable, Equatable {
        public let id: UUID
        /// 何が失敗したか。「お気に入りを変更できませんでした」など。
        public let title: String
        public let reason: ErrorPresentation
        public let subject: Subject?
        public let date: Date
    }

    /// 進行中の処理。完了したら`end`で外す。
    public struct Activity: Sendable, Identifiable, Equatable {
        public let id: String
        public var title: String
        /// 進捗など、文言のあとに添える値。
        public var value: String?
        /// 0から1の進捗。不明なときはnil。
        public var fraction: Double?
        public var subject: Subject?
        /// 行から止められるか。`update(_:onStop:)`で止める操作を渡したときにtrueになる。
        public fileprivate(set) var isStoppable = false

        public init(id: String, title: String, value: String? = nil, fraction: Double? = nil, subject: Subject? = nil) {
            self.id = id
            self.title = title
            self.value = value
            self.fraction = fraction
            self.subject = subject
        }
    }

    /// 残す失敗の数。超えたら古いものから捨てる。
    public static let failureLimit = 30

    /// 始めた順。
    public private(set) var activities: [Activity] = []
    /// 新しい順。
    public private(set) var failures: [Failure] = []
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var store: OperationFailureStore?
    /// 日付が変わった回数。行の時刻を再描画させるために、時刻の表記を作るときに読む。
    private var dayChanges = 0
    @ObservationIgnored private var stopHandlers: [Activity.ID: @MainActor () -> Void] = [:]

    /// - Parameter store: 最近の失敗の保存先。nilならメモリだけに持つ。
    public init(store: OperationFailureStore? = nil, now: @escaping () -> Date = SystemTime.now) {
        self.store = store
        self.now = now
        failures = store?.load() ?? []
    }

    /// 失敗を残す。成功は残さない。
    @discardableResult
    public func recordFailure(title: String, reason: ErrorPresentation, subject: Subject? = nil) -> Failure {
        let failure = Failure(id: UUID(), title: title, reason: reason, subject: subject, date: now())
        failures = Array(([failure] + (store?.load() ?? failures)).prefix(Self.failureLimit))
        store?.save(failures)
        return failure
    }

    /// 失敗を1件消す。ほかのウィンドウで増えた失敗を消さないよう、保存先から再読み込みしてから外す。
    public func removeFailure(_ failureID: Failure.ID) {
        failures = (store?.load() ?? failures).filter { $0.id != failureID }
        store?.save(failures)
    }

    /// 失敗をすべて消す。
    public func removeAllFailures() {
        failures = []
        store?.save(failures)
    }

    /// 以後の失敗を保存しない。ログアウトでは保存した値を消してからセッションを止めるため、止めた通信の失敗で消したキーに書き戻さないようにする。
    public func stopSaving() {
        store = nil
    }

    /// 保存先から最近の失敗を再読み込みする。同じアカウントをほかのウィンドウで開いていると、そちらの失敗が保存先に増えているため。
    public func reloadFailures() {
        guard let store else { return }
        failures = store.load()
    }

    /// 日付が変わったときに呼ぶ。今日の失敗として時刻だけを出していた行に、日付を添え直す。
    public func dayDidChange() {
        dayChanges += 1
    }

    /// 行の時刻。今日なら時刻だけ、今年なら年を省く。
    public func timeText(of failure: Failure, calendar: Calendar = .current, locale: Locale = .autoupdatingCurrent) -> String {
        _ = dayChanges
        return StatusTimestamp.text(for: failure.date, now: now(), style: .absolute, calendar: calendar, locale: locale)
    }

    /// VoiceOverで読む行の時刻。
    public func accessibilityTimeText(of failure: Failure, calendar: Calendar = .current, locale: Locale = .autoupdatingCurrent) -> String {
        _ = dayChanges
        return StatusTimestamp.accessibilityText(for: failure.date, now: now(), style: .absolute, calendar: calendar, locale: locale)
    }

    /// 進行中の処理を足すか、同じidのものを書き換える。書き換えても並びの位置は変えない。
    /// - Parameter onStop: 行から止めたときに行う処理。nilなら行から止められない。
    public func update(_ activity: Activity, onStop: (@MainActor () -> Void)? = nil) {
        var activity = activity
        activity.isStoppable = onStop != nil
        stopHandlers[activity.id] = onStop
        if let index = activities.firstIndex(where: { $0.id == activity.id }) {
            activities[index] = activity
        } else {
            activities.append(activity)
        }
    }

    public func end(_ activityID: Activity.ID) {
        stopHandlers[activityID] = nil
        activities.removeAll { $0.id == activityID }
    }

    /// 行から止める。止めたあとに外すのは、止められた側が`end`で行う。
    public func stop(_ activityID: Activity.ID) {
        stopHandlers[activityID]?()
    }
}

/// 出たままのチップが重なったときに、チップに出す1件を選ぶ。決まりはdocs/notices.mdの「チップ」にある。
public enum PersistentNoticeChoice {
    /// 失敗を優先し、次に進行中の処理、その中では新しいものを選ぶ。
    /// - Parameter items: 出た順（古いものが先）。
    /// - Returns: 選んだ1件と、ほかの件数。空ならnil。
    public static func choose<Item>(_ items: [Item], isFailure: (Item) -> Bool) -> (item: Item, others: Int)? {
        guard let chosen = items.last(where: isFailure) ?? items.last else { return nil }
        return (chosen, items.count - 1)
    }
}
