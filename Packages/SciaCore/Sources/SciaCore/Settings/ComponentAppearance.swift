/// 投稿パーツ以外のコンポーネントが参照する外観項目（docs/appearance.mdの「設定の画面の作り方」）。
/// 独自の設定画面を持たないコンポーネントは、すべての項目を所有者の設定に従って参照する。

/// 編集履歴の行。投稿の行と揃えるため、メディアと段落の間隔は投稿の設定に従う。漢字の字形と絵文字の見せ方は「全体」に従う。文字の大きさはOSのリストの副題で、添付ファイルの変更を示す行だけfootnoteにする。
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

/// 予約投稿の行。添付ファイルは投稿行と表示を揃えるため、投稿メディアの設定に従う。
public struct ScheduledStatusAppearance: AppearanceReads {
    public let media: PostPartAppearance.Media

    public init(_ s: AppearanceSource) {
        media = s.follow(PostPartAppearance.Media.self, as: SettingsTexts.Appearance.scheduledStatusMedia)
    }
}

/// プロフィール画面。ここで参照する項目は、設定の「プロフィール」画面で編集する。
public struct ProfileAppearance: AppearanceReads {
    /// 固定された投稿の添付ファイル。投稿行と表示を揃えるため、投稿メディアの設定に従う。
    public let media: PostPartAppearance.Media
    public let avatar: AvatarAppearance
    /// 名前、自己紹介、プロフィール項目、メモのテキスト。
    public let text: TextAppearance

    public init(_ s: AppearanceSource) {
        media = s.follow(PostPartAppearance.Media.self, as: SettingsTexts.Appearance.pinnedStatusMedia)
        avatar = s.avatar(corners: nil, image: nil)
        text = s.plainText(at: nil)
    }
}

/// アバターと名前を並べる、設定画面を持たないコンポーネント（リストメンバー検索、補完候補、ステータスバー通知、お知らせなど）。
/// アバターとテキストは「全体」の設定に従う。
public struct AccountLabelAppearance: AppearanceReads {
    public let avatar: AvatarAppearance
    public let text: TextAppearance

    public init(_ s: AppearanceSource) {
        avatar = s.avatar(corners: nil, image: nil)
        text = s.plainText(at: nil)
    }
}
