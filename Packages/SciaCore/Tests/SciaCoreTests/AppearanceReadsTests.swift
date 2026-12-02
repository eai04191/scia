import Testing
@testable import SciaCore

/// 読む型が読む項目を、`init`が実際に読んだものから求める。決まりはdocs/appearance.mdの「設定の画面の作り方」にある。
@MainActor
struct AppearanceReadsTests {
    private struct Sample: AppearanceReads {
        let size: Double
        let glyphLanguage: GlyphLanguage
        let showsCustomEmojis: Bool

        init(_ source: AppearanceSource) {
            size = source.value(AppearanceCatalog.avatarSize, at: .part(.avatar))
            glyphLanguage = source.choice(\.glyphLanguage, at: .part(.bodyText))
            showsCustomEmojis = source.choice(\.[showsCustomEmojis: AppearanceTexts.body.id], at: .part(.customEmojis))
        }
    }

    /// 宣言を別に書かず、`init`が読んだ項目が、読む型の項目になる。
    @Test func itemsAreWhatInitReads() {
        #expect(Sample.items == [
            .value(AppearanceCatalog.avatarSize.id),
            .choice(.glyphLanguage),
            .choice(.showsTextCustomEmojis(AppearanceTexts.body.id)),
        ])
    }

    /// 読んだ値は、渡した値から返す。
    @Test func readsTheGivenValues() {
        var choices = AppearanceChoices()
        choices.glyphLanguage = .korean
        let source = AppearanceSource(numbers: { $0 == AppearanceCatalog.avatarSize ? 52 : $0.defaultValue }, choices: choices, resolved: .init(animatesAvatars: true, animatesCustomEmojis: false, mediaDisplay: .hidesSensitive, serverAutoplaysAnimations: false))
        let sample = Sample(source)
        #expect(sample.size == 52)
        #expect(sample.glyphLanguage == .korean)
        #expect(source.animatesAvatars)
    }
}

/// 投稿の部品の読む型が、投稿の外にも効く項目を「全体」に従って読むこと。
@MainActor
struct PostPartAppearanceTests {
    /// アバターを描く部品は、アバターの形と縁取りとアニメーションを「全体」に従って読む。漢字の入りうる文字を描く部品は、漢字の字形も従って読み、英数字だけのハンドルは読まない。
    @Test func globalItemsAreFollowed() {
        let avatar = PostPartAppearance.Avatar.followedItems
        #expect(avatar.map(\.item) == [.value(AppearanceCatalog.avatarCornerRatio.id), .choice(.showsAvatarBorder), .choice(.animatesAvatars)])
        #expect(avatar.allSatisfy { $0.owner == GlobalAppearance.self })
        #expect(PostPartAppearance.Name.followedItems.map(\.item).contains(.choice(.glyphLanguage)))
        #expect(!PostPartAppearance.Handle.followedItems.map(\.item).contains(.choice(.glyphLanguage)))
        #expect(PostPartAppearance.LinkCard.followedItems.map(\.item).contains(.choice(.glyphLanguage)))
        #expect(PostPartAppearance.Handle.followedItems.map(\.item).contains(.choice(.emojiStyle)))
        // 時刻はアプリが作る文字なので、従う項目はない。本文の大きさは差の基準で、同じ値を見せるのではないので従わない。
        #expect(PostPartAppearance.Time.followedItems.isEmpty)
    }
}

/// どの項目も、じかに読む読む型は1つだけ（docs/appearance.mdの「設定の画面の作り方」）。値を変える場所を1か所にするため。
@MainActor
struct AppearanceOwnershipTests {
    static var allReads: [any AppearanceReads.Type] {
        [GlobalAppearance.self, QuotePartAppearance.Box.self]
            + PostLayoutPart.allCases.map(PostPartAppearance.reads(of:)) + AppearancePage.unboundGroupIDs.compactMap(PostPartAppearance.reads(ofGroup:))
            + QuoteLayoutPart.allCases.map(QuotePartAppearance.reads(of:))
            + NotificationLayoutPart.allCases.map(NotificationPartAppearance.reads(of:)) + NotificationAppearancePage.unboundGroupIDs.compactMap(NotificationPartAppearance.reads(ofGroup:))
    }

    @Test func everyItemHasOneOwner() {
        var owners: [AppearanceItem: [String]] = [:]
        for reads in Self.allReads {
            for item in reads.items {
                owners[item, default: []].append(String(describing: reads))
            }
        }
        let shared = owners.filter { $0.value.count > 1 }
        #expect(shared.isEmpty, "2つ以上の読む型がじかに読んでいる: \(shared)")
    }

    /// 従って読む項目は、その持ち主がじかに読んでいる。
    @Test func followedItemsAreOwnedByTheirOwner() {
        for reads in Self.allReads {
            for followed in reads.followedItems {
                #expect(followed.owner.items.contains(followed.item), "\(reads)が従う\(followed.item)を、\(followed.owner)がじかに読んでいない")
            }
        }
    }
}

/// 部品がカスタム絵文字を動かすかは、部品の読む型が読むテキストから決まる。部品ごとの表を別に持たないため、読むテキストを足した部品も、表に足さずに動く。
@MainActor
struct AnimatedEmojiPartsTests {
    private func source(animatingAll: Bool) -> AppearanceSource {
        var choices = AppearanceChoices()
        for text in AppearanceTexts.all where text.emojis == .custom {
            choices[animatesCustomEmojis: text.id] = animatingAll
        }
        return AppearanceSource(numbers: \.defaultValue, choices: choices, resolved: .init(animatesAvatars: false, animatesCustomEmojis: false, mediaDisplay: .hidesSensitive, serverAutoplaysAnimations: false))
    }

    /// どのテキストも動かすときは、人が書いた文字を読む部品だけが動かす。
    @Test func partsReadingWrittenTextAnimate() {
        let expected = Set(PostLayoutPart.allCases.filter { part in
            PostPartAppearance.reads(of: part).items.contains { item in
                if case .text(let id) = item { AppearanceTexts.all.first { $0.id == id }?.emojis == .custom } else { false }
            }
        })
        #expect(!expected.isEmpty)
        #expect(PostRowAppearance(source(animatingAll: true)).animatedEmojiParts == expected)
        #expect(QuoteRowAppearance(source(animatingAll: true)).animatesCustomEmojis)
    }

    /// どのテキストも動かさないときは、どの部品も動かさない。
    @Test func noPartAnimatesWhenNoTextDoes() {
        #expect(PostRowAppearance(source(animatingAll: false)).animatedEmojiParts.isEmpty)
        #expect(!QuoteRowAppearance(source(animatingAll: false)).animatesCustomEmojis)
    }

    /// 名前だけを動かすと、名前の部品だけが動かす。
    @Test func onlyThePartReadingTheTextAnimates() {
        var choices = AppearanceChoices()
        choices[animatesCustomEmojis: AppearanceTexts.name.id] = true
        let source = AppearanceSource(numbers: \.defaultValue, choices: choices, resolved: .init(animatesAvatars: false, animatesCustomEmojis: false, mediaDisplay: .hidesSensitive, serverAutoplaysAnimations: false))
        #expect(PostRowAppearance(source).animatedEmojiParts == [.name])
    }
}

/// 従う行は、持ち主の読む型をまるごと作って従うときだけ1行にまとめ、項目を1つずつ従うときは項目ごとに出す（docs/appearance.mdの「設定の画面の作り方」）。
@MainActor
struct AppearanceFollowTests {
    /// プロフィールは、投稿のメディアをまるごと描くので1行、「全体」の項目は1つずつ読むので項目ごとに出す。
    @Test func profileListsGlobalItemsAndOneMediaRow() {
        let follows = AppearanceFollow.follows(of: ProfileAppearance.self)
        #expect(follows.contains(AppearanceFollow(item: nil, owner: .part(.media), wholeName: SettingsTexts.Appearance.pinnedStatusMedia)))
        #expect(!follows.contains { $0.owner == .part(.media) && $0.item != nil })
        let global = follows.filter { $0.owner == .global }.compactMap(\.item)
        #expect(Set(global) == Set(GlobalAppearance.items).subtracting([.choice(.favouriteSymbol)]))
        #expect(!follows.contains { $0.owner == .global && $0.item == nil })
    }

    /// 項目を1つずつ従う画面は、持ち主の項目をまとめない。
    @Test func notificationRowListsEachItem() {
        let follows = AppearanceFollow.follows(of: NotificationPartAppearance.Row.self)
        #expect(!follows.isEmpty)
        #expect(follows.allSatisfy { $0.item != nil })
    }

    /// まるごと従う行は、従う側の部品の名前を行の名前にする。どこで変えるかは添え書きに出す。
    @Test func quoteMediaIsOneRow() {
        #expect(AppearanceFollow.follows(of: QuotePartAppearance.Media.self).filter { $0.owner == .part(.media) } == [AppearanceFollow(item: nil, owner: .part(.media), wholeName: SettingsTexts.Appearance.quoteMedia)])
    }
}
