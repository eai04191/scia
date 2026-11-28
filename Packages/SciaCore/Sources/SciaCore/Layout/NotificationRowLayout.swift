/// 通知の行のレイアウトに置ける部品。決まりはdocs/notification-layout.mdの「部品」にある。`rawValue`はファイルに書くので、一度使った値は変えない。
public enum NotificationLayoutPart: String, LayoutPart {
    /// 種類のアイコン。投稿の行のアバターの列と同じ幅を取る。
    case symbol
    /// まとめた通知で並べるアバターの列。
    case groupAvatars
    /// 誰が何をしたかの行。名前の前のアバターと「ほかN人」も含めた1つの文。
    case header
    /// フォローなどで、名前の下に添えるハンドル。
    case handle
    case spoiler
    /// 再掲する投稿の本文。
    case body
    /// 再掲する投稿の添付ファイルのサムネイルの列。
    case thumbnails
    /// 引用のある投稿を示す行。
    case quoteNote

    public static let textParts: Set<NotificationLayoutPart> = [.header, .handle, .body]
    public static let inlineSymbolParts: Set<NotificationLayoutPart> = [.symbol]
    public static let fileKind: String? = "notification"
    public static var standardLayout: NotificationLayout { .standard }
    public static var presetKey: String { AppSettings.Keys.notificationLayout }
}

/// 通知の行の、部品の並べ方。決まりはdocs/notification-layout.mdにある。
public typealias NotificationLayout = PartLayout<NotificationLayoutPart>

extension PartLayout where Part == NotificationLayoutPart {
    /// 組み込みのレイアウト。今の通知の行の並びを再現する（docs/notification-layout.mdの「組み込みのレイアウト」）。
    public static var standard: NotificationLayout { NotificationLayoutShape.standard }
}

enum NotificationLayoutShape {
    static let standard: NotificationLayout = {
        typealias Child = NotificationLayout.Child
        let quoted = Child.stack(.vertical, gap: .level(.s2), length: .fit, [
            .part(.spoiler, length: .fit),
            .stack(.vertical, gap: .level(.s3), length: .fit, [
                .part(.body, length: .fit, visibility: .spoilerOpened, lineLimit: LayoutLineLimit(threshold: 2, truncatedLines: 2, ending: .ellipsis)),
                .part(.thumbnails, length: .fit, visibility: .spoilerOpened),
                .part(.quoteNote, length: .fit, visibility: .spoilerOpened),
            ]),
        ])
        return NotificationLayout(root: .grid(NotificationLayout.Grid(columns: [.fit, .fill], rowGap: .level(.s2), alignment: .firstBaseline, children: [
            .spacer, .part(.groupAvatars),
            .part(.symbol, length: .fit), .part(.header),
            .spacer, .part(.handle),
            .spacer, quoted,
        ])))
    }()
}
