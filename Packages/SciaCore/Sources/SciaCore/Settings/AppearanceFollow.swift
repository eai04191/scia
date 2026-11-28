/// 画面の読む型が持ち主に従って読む項目と、値を変える持ち主の画面。従う項目の画面には、今の値と持ち主の画面へ進む行を出す（docs/appearance.mdの「設定の画面の作り方」）。
public struct AppearanceFollow: Hashable, Sendable {
    /// 従う項目。持ち主の読む型をまるごと作って従うときはnilにし、画面へ進む1行にまとめる。
    public let item: AppearanceItem?
    /// 値を変える行を置く画面。
    public let owner: AppearancePage
    /// 持ち主の読む型をまるごと作って従うときの、従う側の部品の名前。行の名前にする。
    public var wholeName: String?

    /// `reads`が従って読む項目のうち、持ち主の画面があるもの。読んだ順に、同じ項目は1つにする。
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

    /// 行の名前。テキストの項目は、テキストの名前を頭に付ける（「本文の大きさ」）。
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

    /// 今の値の文言。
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
