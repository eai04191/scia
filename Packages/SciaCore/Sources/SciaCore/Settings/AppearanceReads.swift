/// 外観の項目1つ。数値の項目、選んで決める項目、テキストの書体（大きさ、太さ、絵文字）のどれか。
public enum AppearanceItem: Hashable, Sendable {
    case value(AppearanceValue.ID)
    case choice(AppearanceChoice)
    case text(AppearanceText.ID)
}

/// 外観の項目を読むコンポーネントが、読む項目をまとめた型。決まりはdocs/appearance.mdの「設定の画面の作り方」にある。
/// 読む項目は`init`で`AppearanceSource`から読み、プロパティに持つ。コンポーネントはこの型だけを受け取り、項目をほかの経路から読まない。
/// どの項目を読むかは、`init`が実際に読んだものを記録して求める（`items`）。宣言と読み方を別に書いて合わせずに済むようにするため。
@MainActor
public protocol AppearanceReads {
    init(_ source: AppearanceSource)
}

extension AppearanceReads {
    /// この型が直接読む項目。この型の画面が所有者になる。既定の値で`init`を走らせ、読んだ項目を記録して求める。
    public static var items: [AppearanceItem] {
        recorded.readItems
    }

    /// この型が所有者に従って読む項目と、その所有者の型。
    public static var followedItems: [AppearanceSource.Followed] {
        recorded.followedItems
    }

    /// 直接読む項目のうち、設定画面で1つのセクションにまとめるもの（`AppearanceSource.section(_:)`）。セクションごとに読んだ順。
    public static var sections: [[AppearanceItem]] {
        recorded.sections.filter { !$0.isEmpty }
    }

    private static var recorded: AppearanceSource {
        let source = AppearanceSource.defaults()
        _ = Self(source)
        return source
    }
}

/// `AppearanceReads`型が直接読む項目を、設定画面に並べる形に分けたもの。画面の項目は、これで`AppearanceReads`型から求める（docs/appearance.mdの「設定の画面の作り方」）。
public struct AppearancePageItems: Sendable {
    /// テキスト。テキストごとに「文字」と「絵文字」のセクションを作る。
    public let texts: [AppearanceText]
    /// テキストの項目とセクションにまとめた項目のほかの、数値の項目。読んだ順。
    public let otherValues: [AppearanceValue]
    /// テキストの選択肢とセクションにまとめた項目のほかの、選んで決める項目。読んだ順。
    public let otherChoices: [AppearanceChoice]
    /// 1つのセクションにまとめる項目（`AppearanceSource.section(_:)`）。
    public let sections: [AppearanceItemSection]

    @MainActor
    public init(_ reads: any AppearanceReads.Type) {
        let texts = reads.items.compactMap { item -> AppearanceText? in
            guard case .text(let id) = item else { return nil }
            guard let text = AppearanceTexts.all.first(where: { $0.id == id }) else { preconditionFailure("テキストの一覧にない: \(id)") }
            return text
        }
        let textValues = Set(texts.flatMap(\.values).map(\.id))
        let textChoices = Set(texts.flatMap(\.emojiChoices))
        let sectioned = reads.sections
        let grouped = Set(sectioned.joined())
        let items = reads.items.filter { !grouped.contains($0) }
        self.texts = texts
        otherValues = items.compactMap { item in
            guard case .value(let id) = item, !textValues.contains(id) else { return nil }
            return Self.value(id)
        }
        otherChoices = items.compactMap { item in
            guard case .choice(let choice) = item, !textChoices.contains(choice) else { return nil }
            return choice
        }
        sections = sectioned.map { items in
            AppearanceItemSection(items: items.map { item in
                switch item {
                case .value(let id): .value(Self.value(id))
                case .choice(let choice): .choice(choice)
                case .text(let id): preconditionFailure("テキストはセクションにまとめず、テキストごとのセクションに並べる: \(id)")
                }
            })
        }
    }

    private static func value(_ id: AppearanceValue.ID) -> AppearanceValue {
        guard let value = valuesByID[id] else { preconditionFailure("数値の項目の一覧にない: \(id)") }
        return value
    }

    private static let valuesByID = Dictionary(uniqueKeysWithValues: (AppearanceCatalog.values + NotificationAppearanceCatalog.values).map { ($0.id, $0) })
}

/// 設定の画面で1つのセクションにまとめる項目。選んで決める項目と数値の項目を、読んだ順に並べる。
public struct AppearanceItemSection: Hashable, Sendable {
    public enum Item: Hashable, Sendable {
        case value(AppearanceValue)
        case choice(AppearanceChoice)
    }

    public let items: [Item]

    public var values: [AppearanceValue] {
        items.compactMap { if case .value(let value) = $0 { value } else { nil } }
    }

    public var choices: [AppearanceChoice] {
        items.compactMap { if case .choice(let choice) = $0 { choice } else { nil } }
    }
}

/// 投稿の外にも効く項目。「全体」の画面が所有者になる（docs/appearance.mdの「設定の画面の作り方」）。ほかの`AppearanceReads`型は、これに従って読む。
public struct GlobalAppearance: AppearanceReads {
    public let favouriteIcon: FavouriteIcon
    public let avatar: AvatarAppearance
    public let glyphLanguage: GlyphLanguage
    public let emojiStyle: EmojiStyle
    public let animatesCustomEmojis: Bool

    public init(_ s: AppearanceSource) {
        // 「全体」の項目は、投稿の外のコンポーネント（メニュー、ステータスバーの通知など）も直接読む。見本の場所は、従って読む部品が記録する。
        glyphLanguage = s.choice(\.glyphLanguage, at: nil)
        emojiStyle = s.choice(\.emojiStyle, at: nil)
        animatesCustomEmojis = s.animatesCustomEmojis
        favouriteIcon = FavouriteIcon.named(s.choice(\.favouriteSymbol, at: nil)) ?? .star
        avatar = s.section { s in
            AvatarAppearance(shape: AvatarShape(cornerRatio: s.value(AppearanceCatalog.avatarCornerRatio, at: nil)), showsBorder: s.choice(\.showsAvatarBorder, at: nil), animates: s.animatesAvatars)
        }
    }
}

/// 外観の項目の値を読み込むためのインターフェース。`AppearanceReads`の`init`にだけ渡す。読んだ項目を記録する。
@MainActor
public final class AppearanceSource {
    private let numbers: (AppearanceValue) -> Double
    private let choices: AppearanceChoices
    /// 選ぶまではサーバーの設定に従う項目の、今の値。
    private let resolved: Resolved
    public private(set) var readItems: [AppearanceItem] = []
    public private(set) var followedItems: [Followed] = []
    /// 項目ごとの、値を当てた見本の場所。直接読んだところと従って読んだところの両方。強調表示は、これを合わせて示す（`AppearanceHighlight.init(_:)`）。
    public private(set) var places: [AppearanceItem: [AppearanceHighlight]] = [:]
    /// 読んだテキストのうち、カスタム絵文字を動かすものの数。部品がカスタム絵文字を動かすかを、部品を読む前後の差で求める（`animatesCustomEmojis(reading:)`）。
    private var animatingTextCount = 0

    /// 所有者に従って読んだ項目。
    public struct Followed: Equatable {
        public let item: AppearanceItem
        public let owner: any AppearanceReads.Type
        /// 所有者の型をまるごと作って従ったときの、従う側の部品の名前（`follow(_:as:)`）。所有者の部品をそのまま描くので、従う行を項目ごとに出さず、この名前の1行にまとめる。
        /// 項目を1つずつ従ったときはnil。
        public let wholeName: String?

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.item == rhs.item && lhs.owner == rhs.owner && lhs.wholeName == rhs.wholeName
        }
    }

    /// 所有者に従って読んでいる間。読んだ項目を、直接読んだ項目ではなく、従った項目として記録する。
    private var followingOwner: (any AppearanceReads.Type)?
    /// 所有者の型をまるごと作って従っている間の、従う側の部品の名前。
    private var wholeName: String?
    /// 直接読んだ項目を、設定画面の1つのセクションにまとめたもの（`section(_:)`）。
    public private(set) var sections: [[AppearanceItem]] = []
    /// 読んでいる間のセクションの、`sections`の中の位置。
    private var openSection: Int?

    /// 選ぶまではサーバーの設定に従う項目の、今の値。
    public struct Resolved: Sendable {
        public var animatesAvatars: Bool
        public var animatesCustomEmojis: Bool
        public var mediaDisplay: MediaDisplay
        /// サーバーの設定「アニメーションGIFを自動再生する」。文字ごとのカスタム絵文字のアニメーションを選ぶまでは、これに従う。
        public var serverAutoplaysAnimations: Bool

        init(animatesAvatars: Bool, animatesCustomEmojis: Bool, mediaDisplay: MediaDisplay, serverAutoplaysAnimations: Bool) {
            self.animatesAvatars = animatesAvatars
            self.animatesCustomEmojis = animatesCustomEmojis
            self.mediaDisplay = mediaDisplay
            self.serverAutoplaysAnimations = serverAutoplaysAnimations
        }
    }

    init(numbers: @escaping (AppearanceValue) -> Double, choices: AppearanceChoices, resolved: Resolved) {
        self.numbers = numbers
        self.choices = choices
        self.resolved = resolved
    }

    /// 設定から読み込むインスタンスを作る。
    /// - Parameter choices: 設定の代わりに読む選択肢。スレッドで開いた投稿のように、組み立てが選択肢を置き換えるときに渡す。
    public convenience init(settings: AppSettings, choices: AppearanceChoices? = nil) {
        self.init(
            numbers: settings.value(of:),
            choices: choices ?? settings.appearance,
            resolved: Resolved(
                animatesAvatars: settings.animatesAvatars,
                animatesCustomEmojis: settings.appearance.animatesCustomEmojis ?? settings.serverAutoplaysAnimations,
                mediaDisplay: settings.mediaDisplay,
                serverAutoplaysAnimations: settings.serverAutoplaysAnimations
            )
        )
    }

    /// 既定の値を返すインスタンスを作る。読んだ項目を記録するのにも使う。
    public static func defaults() -> AppearanceSource {
        AppearanceSource(numbers: \.defaultValue, choices: AppearanceChoices(), resolved: Resolved(animatesAvatars: false, animatesCustomEmojis: false, mediaDisplay: .hidesSensitive, serverAutoplaysAnimations: false))
    }

    private func record(_ item: AppearanceItem, at place: AppearanceHighlight?) {
        if let place, !places[item, default: []].contains(place) {
            places[item, default: []].append(place)
        }
        if let owner = followingOwner {
            let followed = Followed(item: item, owner: owner, wholeName: wholeName)
            if !followedItems.contains(followed) { followedItems.append(followed) }
        } else if !readItems.contains(item) {
            readItems.append(item)
            if let openSection { sections[openSection].append(item) }
        }
    }

    /// 所有者（`owner`）に従って読む。所有者の画面にだけ値を変える行を置き、読んだ型の画面には所有者へ進む行を出す。
    /// 同じ値を見せる決まりがあるときだけ使う（docs/appearance.mdの「設定の画面の作り方」）。
    public func follow<Owner: AppearanceReads, Value>(_ owner: Owner.Type, _ read: (AppearanceSource) -> Value) -> Value {
        let previous = followingOwner
        followingOwner = owner
        defer { followingOwner = previous }
        return read(self)
    }

    /// `read`で直接読む項目を、設定画面の1つのセクションにまとめる。まとめた項目は、選んで決める項目と数値の項目を、読んだ順に並べる。
    public func section<Value>(_ read: (AppearanceSource) -> Value) -> Value {
        let previous = openSection
        sections.append([])
        openSection = sections.count - 1
        defer { openSection = previous }
        return read(self)
    }

    /// 所有者の型をまるごと作って従う。所有者の部品をそのまま描くとき（プロフィールの固定した投稿のメディアなど）に使う。
    /// - Parameter name: 従う側の部品の名前（「固定された投稿のメディア」）。従う行の名前にし、その部品がどこで変わるかを添え書きにする。
    public func follow<Owner: AppearanceReads>(_ owner: Owner.Type, as name: String) -> Owner {
        let previous = wholeName
        wholeName = name
        defer { wholeName = previous }
        return follow(owner) { Owner($0) }
    }

    /// `read`で読むテキストのどれかが、カスタム絵文字を動かすか。
    public func animatesCustomEmojis<Value>(reading read: (AppearanceSource) -> Value) -> (Value, animates: Bool) {
        let before = animatingTextCount
        let value = read(self)
        return (value, animatingTextCount > before)
    }

    /// - Parameter place: 値を当てる見本の場所。見本に出ないコンポーネント（プロフィール、補完の候補など）ではnil。
    public func value(_ item: AppearanceValue, at place: AppearanceHighlight?) -> Double {
        record(.value(item.id), at: place)
        return numbers(item)
    }

    /// 選んで決める項目の、保存した値。`stored`は項目の保存先（`AppearanceChoices`のプロパティ）。
    /// - Parameter place: 値を当てる見本の場所。見本に出ないコンポーネントではnil。
    public func choice<Value>(_ stored: KeyPath<AppearanceChoices, Value>, at place: AppearanceHighlight?) -> Value {
        guard let item = AppearanceChoice.stored(at: stored) else {
            preconditionFailure("選んで決める項目の保存先ではない: \(stored)")
        }
        record(.choice(item), at: place)
        return choices[keyPath: stored]
    }

    /// テキストの書体と絵文字。文字の出どころ（`AppearanceText.emojis`）に応じて、アプリ全体の項目も読む。
    /// 漢字の字形は漢字の入りうる文字（`mayContainCJK`）だけが、カスタム絵文字は人が書いた文字（`.custom`）だけが、絵文字の字形は絵文字の入りうる文字（`.none`でない）だけが読む。
    /// 参照しても表示の変わらない文字に、その項目の行を出さないため（docs/appearance.mdの「設定の画面の作り方」）。
    public func text(_ text: AppearanceText) -> TextAppearance {
        record(.text(text.id), at: text.highlight)
        let isWritten = text.emojis == .custom
        let showsCustom: Bool
        let animatesCustom: Bool
        if isWritten {
            showsCustom = text.hasShowsCustomEmojisSwitch ? choice(\.[showsCustomEmojis: text.id], at: text.customEmojiHighlight) : true
            record(.choice(.animatesTextCustomEmojis(text.id)), at: text.customEmojiHighlight)
            // 選ぶまでは、サーバーの設定に従う。
            animatesCustom = choices[animatesCustomEmojis: text.id] ?? resolved.serverAutoplaysAnimations
        } else {
            showsCustom = true
            animatesCustom = false
        }
        if animatesCustom { animatingTextCount += 1 }
        return TextAppearance(
            size: numbers(text.size),
            weight: numbers(text.weight),
            emojis: TextEmojiSettings(
                customScale: text.customEmojiScale.map(numbers) ?? 1,
                unicodeScale: text.emojiScale.map(numbers) ?? 1,
                showsCustom: showsCustom,
                animatesCustom: animatesCustom
            ),
            glyphLanguage: text.mayContainCJK ? follow(GlobalAppearance.self) { $0.choice(\.glyphLanguage, at: text.highlight) } : nil,
            emojiStyle: text.emojis == .none ? nil : follow(GlobalAppearance.self) { $0.choice(\.emojiStyle, at: text.emojiHighlight) }
        )
    }

    /// 外観の項目のテキストを持たない、人が書いた文字（プロフィール、補完の候補、お知らせなど）の書体と絵文字。
    /// 大きさと太さは持たず、漢字の字形、絵文字の字形、カスタム絵文字のアニメーションを「全体」に従って読む。
    /// - Parameter place: 文字を描く見本の場所。見本に出ないコンポーネントではnil。
    public func plainText(at place: AppearanceHighlight?) -> TextAppearance {
        follow(GlobalAppearance.self) { s in
            s.record(.choice(.animatesCustomEmojis), at: place)
            return TextAppearance(
                size: 0,
                weight: Double(TextWeight.regular.rawValue),
                emojis: TextEmojiSettings(customScale: 1, unicodeScale: 1, showsCustom: true, animatesCustom: s.resolved.animatesCustomEmojis),
                glyphLanguage: s.choice(\.glyphLanguage, at: place),
                emojiStyle: s.choice(\.emojiStyle, at: place)
            )
        }
    }

    /// アバターの形、縁取り、アニメーション。アバターを描くコンポーネントは、どれも「全体」に従ってこれを読む。
    /// - Parameter corners: 角の丸さを当てる見本の場所。
    /// - Parameter image: アバターの画像を描く見本の場所。縁取りとアニメーションを当てる。
    public func avatar(corners: AppearanceHighlight?, image: AppearanceHighlight?) -> AvatarAppearance {
        follow(GlobalAppearance.self) { s in
            let shape = AvatarShape(cornerRatio: s.value(AppearanceCatalog.avatarCornerRatio, at: corners))
            let showsBorder = s.choice(\.showsAvatarBorder, at: image)
            s.record(.choice(.animatesAvatars), at: image)
            return AvatarAppearance(shape: shape, showsBorder: showsBorder, animates: s.resolved.animatesAvatars)
        }
    }

    /// 添付ファイルを開く前にぼかすか。選ぶまではサーバーの設定に従う。
    public func mediaDisplay(at place: AppearanceHighlight?) -> MediaDisplay {
        record(.choice(.mediaDisplay), at: place)
        return resolved.mediaDisplay
    }

    /// カスタム絵文字のアニメーションを再生するか。選ぶまではサーバーの設定に従う。
    public var animatesCustomEmojis: Bool {
        record(.choice(.animatesCustomEmojis), at: nil)
        return resolved.animatesCustomEmojis
    }

    /// アバターのアニメーションを再生するか。選ぶまではサーバーの設定に従う。
    public var animatesAvatars: Bool {
        record(.choice(.animatesAvatars), at: nil)
        return resolved.animatesAvatars
    }
}

/// テキストの書体と絵文字の、読み込んだ値。
public struct TextAppearance: Sendable, Equatable {
    /// 大きさ。本文はiPhoneの文字サイズが標準のときとの差、ほかの文字は本文との差（`AppearanceValue.Unit`）。
    public var size: Double
    /// 太さ（`TextWeight`の`rawValue`）。
    public var weight: Double
    public var emojis: TextEmojiSettings
    /// 漢字とかなの字形。人が書いた文字だけが持ち、ほかは端末の言語で描く。
    public var glyphLanguage: GlyphLanguage?
    /// 絵文字の字形。絵文字の入らない文字ではnil。
    public var emojiStyle: EmojiStyle?
}

/// アバターの形、縁取り、アニメーションの、読み込んだ値。
public struct AvatarAppearance: Sendable, Equatable {
    public var shape: AvatarShape
    /// 縁に細い線を引く。
    public var showsBorder: Bool
    public var animates: Bool

    public init(shape: AvatarShape, showsBorder: Bool, animates: Bool) {
        self.shape = shape
        self.showsBorder = showsBorder
        self.animates = animates
    }
}
