/// 投稿の部品の画面のほかのコンポーネントの、読む見た目の項目（docs/appearance.mdの「設定の画面の作り方」）。
/// 設定の画面を持たないコンポーネントは、どの項目も持ち主に従って読む。

/// 編集履歴の行。投稿の行と同じ見た目にするため、本文とメディアは投稿の部品に従う。
public struct EditHistoryAppearance: AppearanceReads {
    public let media: PostPartAppearance.Media
    public let paragraphSpacing: Double
    public let text: TextAppearance

    public init(_ s: AppearanceSource) {
        media = s.follow(PostPartAppearance.Media.self, as: SettingsTexts.Appearance.editHistoryMedia)
        paragraphSpacing = s.follow(PostPartAppearance.Body.self) { $0.value(AppearanceCatalog.paragraphSpacing, at: .firstOf([.part(.bodyParagraphGaps), .part(.bodyText)])) }
        text = s.plainText(at: nil)
    }
}

/// 予約投稿の行。添付ファイルは、投稿の行と同じ見た目にするため、投稿のメディアに従う。
public struct ScheduledStatusAppearance: AppearanceReads {
    public let media: PostPartAppearance.Media

    public init(_ s: AppearanceSource) {
        media = s.follow(PostPartAppearance.Media.self, as: SettingsTexts.Appearance.scheduledStatusMedia)
    }
}

/// プロフィールの画面。設定の「プロフィール」の画面が、ここで読む項目の画面になる。
public struct ProfileAppearance: AppearanceReads {
    /// 固定された投稿の添付ファイル。投稿の行と同じ見た目にするため、投稿のメディアに従う。
    public let media: PostPartAppearance.Media
    public let avatar: AvatarAppearance
    /// 名前、自己紹介、プロフィールの項目、メモの文字。
    public let text: TextAppearance

    public init(_ s: AppearanceSource) {
        media = s.follow(PostPartAppearance.Media.self, as: SettingsTexts.Appearance.pinnedStatusMedia)
        avatar = s.avatar(corners: nil, image: nil)
        text = s.plainText(at: nil)
    }
}

/// アバターと名前を並べる、設定の画面を持たないコンポーネント（リストのメンバーの検索、補完の候補、ステータスバーの通知、お知らせなど）。
/// アバターと文字は「全体」に従う。
public struct AccountLabelAppearance: AppearanceReads {
    public let avatar: AvatarAppearance
    public let text: TextAppearance

    public init(_ s: AppearanceSource) {
        avatar = s.avatar(corners: nil, image: nil)
        text = s.plainText(at: nil)
    }
}
