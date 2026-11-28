/// 「通知の見た目」で開く、1つの部品か、部品に結び付かない分類の画面。決まりはdocs/notification-layout.mdの「「通知の見た目」の項目」と「編集画面」にある。
public enum NotificationAppearancePage: Hashable, Sendable {
    case part(NotificationLayoutPart)
    case group(AppearanceGroup.ID)

    /// 部品に結び付かない分類。トップの木の下に、この順に並べる。
    public static let unboundGroupIDs: [AppearanceGroup.ID] = ["context"]

    /// すべての画面。部品の並び（`NotificationLayoutPart.allCases`）のあとに、部品に結び付かない分類。
    public static let all: [NotificationAppearancePage] = NotificationLayoutPart.allCases.map(NotificationAppearancePage.part) + unboundGroupIDs.map(NotificationAppearancePage.group)

    public var title: String {
        switch self {
        case .part(let part): NotificationLayoutEditorTexts.title(of: part)
        case .group(let id): NotificationAppearanceCatalog.groups.first { $0.id == id }?.title ?? id
        }
    }

    /// `scia://settings/notification-appearance/<名前>`の名前。部品の`rawValue`か、分類のID。
    public var urlName: String {
        switch self {
        case .part(let part): part.rawValue
        case .group(let id): id
        }
    }

    public init?(urlName: String) {
        if let part = NotificationLayoutPart(rawValue: urlName) {
            self = .part(part)
        } else if Self.unboundGroupIDs.contains(urlName) {
            self = .group(urlName)
        } else {
            return nil
        }
    }

    /// 数値の項目。並べる順。
    public var values: [AppearanceValue] {
        typealias N = NotificationAppearanceCatalog
        switch self {
        case .part(.symbol): return [N.symbolText, N.symbolSpacing]
        case .part(.groupAvatars): return [N.groupAvatarSize, N.groupAvatarSpacing]
        case .part(.header): return [N.headerText, N.headerAvatarSize, N.headerAvatarNameSpacing]
        case .part(.handle): return [N.accountText]
        case .part(.body): return [N.quotedBodyText, N.quotedBodyLines]
        case .part(.thumbnails): return [N.quotedThumbnailSize, N.quotedThumbnailSpacing]
        case .part(.quoteNote): return [N.quotedNoteText]
        // 注意書きは、投稿と同じ部品で描き、見た目は「投稿の見た目」で決める。
        case .part(.spoiler): return []
        case .group(let id): return N.groups.first { $0.id == id }?.values ?? []
        }
    }

    /// 見本に出す通知の分類（`NotificationAppearancePreviewSamples.sampleIDs(for:)`）。その画面の部品か項目が出る通知にする。
    public var sampleGroups: Set<AppearanceGroup.ID> {
        switch self {
        case .part(.symbol): ["symbol"]
        case .part(.groupAvatars): ["group"]
        case .part(.header): ["header"]
        case .part(.handle): ["account"]
        case .part(.spoiler): ["spoiler"]
        case .part(.body), .part(.thumbnails), .part(.quoteNote): ["quoted"]
        case .group(let id): [id]
        }
    }

    /// トップの画面の見本に出す通知の分類。どの部品も、どれかの行に出るようにする。
    public static let overviewSampleGroups: Set<AppearanceGroup.ID> = ["group", "account", "quoted"]
}

/// 通知のレイアウトの編集画面の文言。
public enum NotificationLayoutEditorTexts {
    public static func title(of part: NotificationLayoutPart) -> String {
        switch part {
        case .symbol: "種類の記号"
        case .groupAvatars: "まとめた通知のアイコン"
        case .header: "誰が何をしたかの行"
        case .handle: "フォローなどのハンドル"
        case .spoiler: PostLayoutEditorTexts.title(of: PostLayoutPart.spoiler)
        case .body: "再掲する投稿の本文"
        case .thumbnails: "再掲する投稿のサムネイル"
        case .quoteNote: "引用のある投稿を示す行"
        }
    }

    /// 書き出すファイルの名前。拡張子は付けない。
    public static let layoutFileName = "Sciaの通知のレイアウト"
}
