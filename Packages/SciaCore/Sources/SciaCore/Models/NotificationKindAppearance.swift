/// 通知の種類ごとのアイコン、色、文言。
public struct NotificationAppearance: Sendable {
    /// 操作したアカウントの名前の前後に置く文言。
    public struct Phrase: Sendable {
        public let before: String
        public let after: String
        public let includesName: Bool

        public static func named(_ after: String) -> Phrase {
            named("", after)
        }

        public static func named(_ before: String, _ after: String) -> Phrase {
            Phrase(before: before, after: after, includesName: true)
        }

        public static func unnamed(_ text: String) -> Phrase {
            Phrase(before: text, after: "", includesName: false)
        }
    }

    /// アイコンの色。描画側がその画面のカラーに解決する。
    public enum Tint: Sendable {
        /// アプリのアクセントカラー。
        case accent
        case green
        case orange
        /// セカンダリテキストの色。
        case secondary
    }

    public let symbolName: String
    public let tint: Tint
    public let phrase: Phrase

    public init(_ kind: MastodonNotification.Kind, favouriteIcon: FavouriteIcon = .star) {
        (symbolName, tint, phrase) = switch kind {
        case .mention: ("at", .accent, .named("からのメンション"))
        case .status: ("bell.fill", .accent, .named("が投稿しました"))
        case .reblog: ("arrow.2.squarepath", .green, .named("がブーストしました"))
        case .favourite: (favouriteIcon.fill, .orange, .named("がお気に入りに登録しました"))
        case .follow: ("person.fill.badge.plus", .accent, .named("にフォローされました"))
        case .followRequest: ("person.badge.clock.fill", .accent, .named("からフォローリクエストが届きました"))
        case .poll: ("chart.bar.fill", .accent, .unnamed("投票が終了しました"))
        case .update: ("pencil", .secondary, .named("がブーストした投稿を編集しました"))
        case .quote: ("quote.bubble.fill", .accent, .named("が引用しました"))
        case .quotedUpdate: ("pencil", .secondary, .named("引用した投稿を", "が編集しました"))
        // 行の描画では、リアクションの絵文字が取得できればこのアイコンの代わりに絵文字を表示する。
        case .emojiReaction: ("face.smiling", .orange, .named("がリアクションしました"))
        // 未知の種類の通知も、誰からの通知かだけは分かるように表示する。
        case .other(let rawValue): ("bell", .secondary, .named("からの通知（\(rawValue)）"))
        }
    }
}
