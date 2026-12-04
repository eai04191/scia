/// 画面が参照する設定型が所有者へ委譲して読み込む項目と、値を変更する所有者の画面。参照側の画面には、現在の値と所有者の画面へ進む行を表示する（docs/appearance.mdの「設定の画面の作り方」）。
public struct AppearanceFollow: Hashable, Sendable {
    /// 参照する項目。所有者の設定型を丸ごと生成して参照する場合はnilにし、画面へ進む1行にまとめる。
    public let item: AppearanceItem?
    /// 値を変更する行が置かれた画面。
    public let owner: AppearancePage
    /// 所有者の設定型を丸ごと生成して参照する場合の、参照側パーツの名前。行のタイトルとして使う。
    public var wholeName: String?

    /// `reads`が他を参照して読み込む項目のうち、所有者の画面が存在するもの。読み込んだ順で重複を除く。
    @MainActor
    public static func follows(of reads: any AppearanceReads.Type) -> [AppearanceFollow] {
        var follows: [AppearanceFollow] = []
        for entry in reads.followedItems where entry.owner != reads {
            guard let owner = AppearancePage.owners.first(where: { $0.reads == entry.owner }) else { continue }
            let follow = AppearanceFollow(item: entry.wholeName == nil ? entry.item : nil, owner: owner, wholeName: entry.wholeName)
            if !follows.contains(follow) { follows.append(follow) }
        }
        return follows
    }

    /// 行のタイトル。テキストの項目は、テキストの名前を先頭に付ける（「本文の大きさ」）。
    public var title: String {
        guard let item else { return wholeName ?? owner.title }
        switch item {
        case .value(let id):
            guard let value = Self.value(id) else { return id }
            return AppearanceTexts.text(of: value).map { $0.qualifiedTitle(value.title) } ?? value.title
        case .choice(let choice):
            return choice.text.map { $0.qualifiedTitle(choice.title) } ?? choice.title
        case .text(let id):
            return AppearanceTexts.text(id: id)?.name ?? id
        }
    }

    /// 現在の値を表す文言。
    @MainActor
    public func valueText(in settings: AppSettings) -> String? {
        guard let item else { return nil }
        switch item {
        case .value(let id):
            guard let value = Self.value(id) else { return nil }
            let number = settings.value(of: value)
            return value.namedValues?.option(for: number)?.title ?? PresetComparison.valueText(number, value)
        case .choice(let choice):
            return switch choice.control {
            case .toggle(let keyPath): settings[keyPath: keyPath] ? SettingsTexts.Presets.on : SettingsTexts.Presets.off
            case .options(let options): options.titles[options.selectedIndex(settings)]
            case .text(let keyPath), .symbol(let keyPath): settings[keyPath: keyPath]
            }
        case .text:
            return nil
        }
    }

    private static func value(_ id: AppearanceValue.ID) -> AppearanceValue? {
        (AppearanceCatalog.values + NotificationAppearanceCatalog.values).first { $0.id == id }
    }
}
