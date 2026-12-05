import Foundation

/// 「外観」の「通知」で開く、1つの部品か、部品に結び付かないグループの画面。決まりはdocs/notification-layout.mdの「「外観」の「通知」の項目」と「編集画面」にある。
public enum NotificationAppearancePage: Hashable, Sendable {
    case part(NotificationLayoutPart)
    case group(AppearanceGroup.ID)

    /// 部品に結び付かない分類。トップのツリーの下に、この順に並べる。
    public static let unboundGroupIDs: [AppearanceGroup.ID] = ["context", "row"]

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

    /// 画面の項目を読む型。画面に並べる項目は、この型がじかに読む項目から求める（docs/appearance.mdの「設定の画面の作り方」）。
    @MainActor
    public var reads: any AppearanceReads.Type {
        switch self {
        case .part(let part): NotificationPartAppearance.reads(of: part)
        case .group(let id):
            if let reads = NotificationPartAppearance.reads(ofGroup: id) { reads } else { preconditionFailure("読む型のない分類: \(id)") }
        }
    }

    @MainActor
    private var items: AppearancePageItems { AppearancePageItems(reads) }

    /// 部品が表示するテキスト。テキストごとに「文字」と「絵文字」のセクションを作る（docs/appearance.mdの「テキスト」）。
    @MainActor
    public var texts: [AppearanceText] { items.texts }

    /// 数値の項目。テキストの項目のあとに、ほかの項目を並べる。
    @MainActor
    public var values: [AppearanceValue] {
        let items = items
        return items.texts.flatMap(\.values) + items.otherValues
    }

    /// テキストの項目のほかの、数値の項目。
    @MainActor
    public var otherValues: [AppearanceValue] { items.otherValues }

    /// 4辺の余白のボックスの図で決める項目。
    @MainActor
    public var paddingBoxes: [AppearancePaddingBox] {
        let values = values
        return NotificationAppearanceCatalog.paddingBoxes.filter { box in box.values.allSatisfy(values.contains) }
    }

    /// ボックスの図で決める余白と、テキストの項目を除いた数値の項目。
    @MainActor
    public var mainValues: [AppearanceValue] {
        let boxed = Set(paddingBoxes.flatMap(\.values))
        return otherValues.filter { !boxed.contains($0) }
    }

    /// 選んで決める項目。
    @MainActor
    public var choices: [AppearanceChoice] {
        let items = items
        return items.otherChoices + items.texts.flatMap(\.emojiChoices)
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
        case .symbol: String(localized: "種類のアイコン", bundle: .module)
        case .groupAvatars: String(localized: "まとめた通知のアバター", bundle: .module)
        case .header: String(localized: "誰が何をしたかの行", bundle: .module)
        case .handle: String(localized: "フォローなどのハンドル", bundle: .module)
        case .spoiler: PostLayoutEditorTexts.title(of: PostLayoutPart.spoiler)
        case .body: String(localized: "再掲する投稿の本文", bundle: .module)
        case .thumbnails: String(localized: "再掲する投稿のサムネイル", bundle: .module)
        case .quoteNote: String(localized: "引用のある投稿を示す行", bundle: .module)
        }
    }
}
