public import Foundation

/// 投稿の名前の行に、表示名とacctをどう並べるか。
public enum StatusNameStyle: String, Codable, CaseIterable, Sendable {
    case nameAndAcct
    case nameOnly
    case acctOnly
    case acctAndName
    /// 名前もハンドルも表示しない。
    case none

    /// 表示する順序。先頭を強調し、2つ目は控えめに表示する。
    public var parts: [StatusNamePart] {
        switch self {
        case .nameAndAcct: [.displayName, .acct]
        case .nameOnly: [.displayName]
        case .acctOnly: [.acct]
        case .acctAndName: [.acct, .displayName]
        case .none: []
        }
    }
}

public enum StatusNamePart: Sendable {
    case displayName
    case acct
}

/// 投稿時刻の表示形式。
public enum StatusTimeStyle: String, Codable, CaseIterable, Sendable {
    /// 「3分」のような相対時間表記。1週間以上前は日付表記にする。
    case relative
    /// 「10/3 12:34」のような絶対日時表記。
    case absolute
}

/// アバターの形状。角丸の度合いを一辺に対する比率で保持し、0.5で円形になる。
public struct AvatarShape: Hashable, Sendable {
    public static let cornerRatioRange: ClosedRange<Double> = 0...0.5
    public static let circle = AvatarShape(cornerRatio: 0.5)
    public static let roundedSquare = AvatarShape(cornerRatio: 0.2)

    public let cornerRatio: Double

    /// 範囲外の値は有効範囲内にクランプする。
    public init(cornerRatio: Double) {
        self.cornerRatio = cornerRatio.isFinite ? min(max(cornerRatio, Self.cornerRatioRange.lowerBound), Self.cornerRatioRange.upperBound) : Self.roundedSquare.cornerRatio
    }

    /// 一辺が`side`のアバターの角の半径。
    public func cornerRadius(side: Double) -> Double {
        side * cornerRatio
    }
}

/// リンクカードのサムネイルをカードのどちらの端に配置するか。レイアウト方向（RTL等）によらず物理的な左右を指定する。
/// テキストはこれに影響されず、言語の書字方向に合わせる。
public enum LinkCardThumbnailSide: String, Codable, CaseIterable, Sendable {
    case left
    case right
}

/// タイムライン投稿の添付メディアの配置方法。
public enum MediaArrangement: String, Codable, CaseIterable, Sendable {
    /// 本文の下に行幅いっぱいで配置する。
    case belowBody
    /// 本文の右に小さな正方形で表示し、2件以上は重ねて表示する。
    case besideBody
}

/// 引用およびX投稿のカード内における添付メディアの配置方法。仕様はdocs/timeline-media.mdにある。
public enum EmbedMediaArrangement: String, Codable, CaseIterable, Sendable {
    /// 投稿本体の配置方法に従う。
    case sameAsPost
    case belowBody
    case besideBody

    /// 投稿本体の配置方法が`post`のときに、カード内で使用する配置方法。
    public func resolved(post: MediaArrangement) -> MediaArrangement {
        switch self {
        case .sameAsPost: post
        case .belowBody: .belowBody
        case .besideBody: .besideBody
        }
    }
}

/// お気に入りとブーストのグロー表示にアイコンを添えるかどうか。
public enum ReactionGlowIcons: String, Codable, CaseIterable, Sendable {
    case none
    /// 下端にブーストとお気に入りのアイコンを1つずつ配置する。
    case atBottom
    /// 下端に小さなアイコンをサイズと不透明度を変えて散りばめる。
    case scattered
}

/// ライトモード時のお気に入りグロー色。ダークモードでは常に黄色にする。
public enum ReactionGlowLightFavouriteColor: String, Codable, CaseIterable, Sendable {
    /// 白背景では黄色が視認しづらいため、デフォルトはオレンジとする。
    case orange
    case yellow
}

public enum StatusTimestamp {
    /// 相対表記で、日付に切り替えるまでの日数。
    static let relativeDays = 7

    /// `now`時点における`date`の表示文字列。日付と時刻は`calendar`のタイムゾーンと暦法で計算する。
    /// 日時のフォーマット順は端末の地域と12時間制設定（`locale`）に従う（日本の24時間制なら「12:34」「10/3 12:34」「2025/10/3 12:34」）。
    /// 端末の時計の遅れ等で`date`が未来になっても、0秒前として扱う。
    public static func text(
        for date: Date,
        now: Date,
        style: StatusTimeStyle,
        calendar: Calendar = .current,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        format(date, now: now, style: style, calendar: calendar, locale: locale, month: .defaultDigits)
    }

    /// VoiceOver用の読み上げ文字列。「10/3」を分数として読まないよう、月を名称で表記する（「10月3日」）。その他は`text`と同じ。
    public static func accessibilityText(
        for date: Date,
        now: Date,
        style: StatusTimeStyle,
        calendar: Calendar = .current,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        format(date, now: now, style: style, calendar: calendar, locale: locale, month: .wide)
    }

    private static func format(
        _ date: Date,
        now: Date,
        style: StatusTimeStyle,
        calendar: Calendar,
        locale: Locale,
        month: Date.FormatStyle.Symbol.Month
    ) -> String {
        let format = DateFormat(now: now, calendar: calendar, locale: locale, month: month)
        return switch style {
        case .relative: relativeText(for: date, now: now, format: format)
        case .absolute: format.dateAndTime(date)
        }
    }

    private static func relativeText(for date: Date, now: Date, format: DateFormat) -> String {
        let seconds = max(Int(now.timeIntervalSince(date)), 0)
        switch seconds {
        case ..<60: return String(localized: "\(seconds)秒", bundle: .module)
        case ..<3_600: return String(localized: "\(seconds / 60)分", bundle: .module)
        case ..<86_400: return String(localized: "\(seconds / 3_600)時間", bundle: .module)
        case ..<(86_400 * relativeDays): return String(localized: "\(seconds / 86_400)日", bundle: .module)
        default: return format.date(date)
        }
    }

    /// 端末の地域の並べ方で書く日付と時刻。今日なら時刻だけ、今年なら年を省く。
    private struct DateFormat {
        let now: Date
        let calendar: Calendar
        let style: Date.FormatStyle
        let month: Date.FormatStyle.Symbol.Month

        init(now: Date, calendar: Calendar, locale: Locale, month: Date.FormatStyle.Symbol.Month) {
            self.now = now
            self.calendar = calendar
            style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            self.month = month
        }

        func date(_ date: Date) -> String {
            date.formatted(dayStyle(for: date))
        }

        func dateAndTime(_ date: Date) -> String {
            guard !calendar.isDate(date, inSameDayAs: now) else { return date.formatted(style.hour().minute()) }
            return date.formatted(dayStyle(for: date).hour().minute())
        }

        private func dayStyle(for date: Date) -> Date.FormatStyle {
            let monthDay = style.month(month).day()
            return calendar.isDate(date, equalTo: now, toGranularity: .year) ? monthDay : monthDay.year()
        }
    }
}
