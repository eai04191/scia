import Foundation

/// 通知の種類ごとのアイコン、色、文言。
public struct NotificationAppearance: Sendable {
    /// 操作したアカウントの名前を入れた文。言語で語順が変わっても、文を丸ごと1つの文言にできるよう、名前を受け取って文を返す。
    public struct Phrase: Sendable {
        private let sentence: @Sendable (String) -> String
        public let includesName: Bool

        /// 名前の前に置く文。名前を入れない文では、文の全体。
        public var before: String { parts.before }
        /// 名前の後ろに置く文。
        public var after: String { parts.after }

        private var parts: (before: String, after: String) {
            includesName ? TextLists.split(sentence) : (sentence(""), "")
        }

        /// `name`（まとめた通知では、ほかの人の数を添えた名前）を入れた文。名前を入れない文では`name`を使わない。
        public func text(name: String) -> String {
            sentence(name)
        }

        static func named(_ sentence: @escaping @Sendable (String) -> String) -> Phrase {
            Phrase(sentence: sentence, includesName: true)
        }

        static func unnamed(_ text: String) -> Phrase {
            Phrase(sentence: { _ in text }, includesName: false)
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
        case .mention: ("at", .accent, .named { String(localized: "\($0)からのメンション", bundle: .module) })
        case .status: ("bell.fill", .accent, .named { String(localized: "\($0)が投稿しました", bundle: .module) })
        case .reblog: ("arrow.2.squarepath", .green, .named { String(localized: "\($0)がブーストしました", bundle: .module) })
        case .favourite: (favouriteIcon.fill, .orange, .named { String(localized: "\($0)がお気に入りに登録しました", bundle: .module) })
        case .follow: ("person.fill.badge.plus", .accent, .named { String(localized: "\($0)にフォローされました", bundle: .module) })
        case .followRequest: ("person.badge.clock.fill", .accent, .named { String(localized: "\($0)からフォローリクエストが届きました", bundle: .module) })
        case .poll: ("chart.bar.fill", .accent, .unnamed(String(localized: "投票が終了しました", bundle: .module)))
        case .update: ("pencil", .secondary, .named { String(localized: "\($0)がブーストした投稿を編集しました", bundle: .module) })
        case .quote: ("quote.bubble.fill", .accent, .named { String(localized: "\($0)が引用しました", bundle: .module) })
        case .quotedUpdate: ("pencil", .secondary, .named { String(localized: "引用した投稿を\($0)が編集しました", bundle: .module) })
        // 行の描画では、リアクションの絵文字が取得できればこのアイコンの代わりに絵文字を表示する。
        case .emojiReaction: ("face.smiling", .orange, .named { String(localized: "\($0)がリアクションしました", bundle: .module) })
        // 未知の種類の通知も、誰からの通知かだけは分かるように表示する。
        case .other(let rawValue): ("bell", .secondary, .named { String(localized: "\($0)からの通知（\(rawValue)）", bundle: .module) })
        }
    }
}
