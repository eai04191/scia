public import Foundation

/// https://docs.joinmastodon.org/entities/CustomEmoji/
public struct CustomEmoji: Codable, Hashable, Sendable {
    public let shortcode: String
    public let url: URL
    /// 静止画バージョン。
    public let staticUrl: URL
    /// 絵文字をホストするサーバー。nilならログイン中のサーバー。APIは返さないため、投稿やアカウントのデコード時に投稿者側のサーバーを設定する。
    /// Mastodonは本文や表示名の絵文字を投稿者のサーバーの絵文字から割り当てるため（docs/animated-custom-emoji.mdの「絵文字ごとの描き方」）。
    /// 投稿やアカウントはデコードのたびに付け直す。保存済みの絵文字（補完候補で選んだ人の表示名など）は、保存時のサーバー情報をそのまま復元する。
    public internal(set) var domain: String?

    public init(shortcode: String, url: URL, staticUrl: URL, domain: String? = nil) {
        self.shortcode = shortcode
        self.url = url
        self.staticUrl = staticUrl
        self.domain = domain
    }

    /// 画像のURLが読み込み可能なスキームでない場合は、絵文字自体のデコードを失敗させる。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        shortcode = try container.decode(String.self, forKey: .shortcode)
        url = try container.decodeRequiredURL(.media, forKey: .url)
        staticUrl = try container.decodeRequiredURL(.media, forKey: .staticUrl)
        domain = container.decodeLossyIfPresent(String.self, forKey: .domain)
    }

    /// 絵文字の画像を、メディアメニューとビューアで扱う添付ファイルとして表す。
    /// 元画像はアニメーションすることがあるため、共有・保存用の`url`にはそのまま渡し、静止画バージョンをプレースホルダー用の`previewUrl`にする。
    /// IDは添付ファイルのIDと混ざらないよう画像URLから作る。サーバーごとに同じショートコードで別の絵文字がありうるため、ショートコードは使わない。
    public var attachment: MediaAttachment {
        MediaAttachment(id: "emoji:\(url.absoluteString)", type: .image, url: url, previewUrl: staticUrl)
    }
}

extension [CustomEmoji] {
    /// `domain`のサーバーの絵文字として付け直したもの。
    func owned(by domain: String?) -> [CustomEmoji] {
        map { emoji in
            var emoji = emoji
            emoji.domain = domain
            return emoji
        }
    }
}

extension Account {
    /// このアカウントが使う本文や表示名の絵文字が属するサーバー。ログイン中のサーバーのアカウントならnil。
    var emojiDomain: String? { Self.emojiDomain(ofAcct: acct) }

    static func emojiDomain(ofAcct acct: String) -> String? {
        let parts = acct.split(separator: "@", maxSplits: 1)
        return parts.count > 1 ? String(parts[1]) : nil
    }
}

extension Status {
    /// 投稿の行に表示するカスタム絵文字。本文、注意書き、投票の選択肢、投稿者の表示名に含まれる絵文字を順に並べる。
    /// ブーストなら元の投稿の絵文字に、ブーストした人の表示名の絵文字を続ける。同じURLの絵文字は先に出るほうで1度だけ数える。
    public var emojisInRow: [CustomEmoji] {
        var seen: Set<URL> = []
        let booster = reblog == nil ? [] : account.displayNameEmojis
        return (displayed.emojis + (displayed.poll?.emojis ?? []) + displayed.account.displayNameEmojis + booster).filter { seen.insert($0.url).inserted }
    }
}

extension Account {
    /// 表示名に含まれるカスタム絵文字を出現順に並べる。`emojis`は自己紹介や補足情報の絵文字も含むため、表示名で使っているものに絞る。
    public var displayNameEmojis: [CustomEmoji] {
        RichText.plain(displayNameOrUsername, emojis: emojis).blocks.flatMap(\.inlines).compactMap { inline in
            if case .emoji(let emoji) = inline { emoji } else { nil }
        }
    }
}

extension MastodonNotification {
    /// 通知の行に表示するカスタム絵文字。対象の投稿の絵文字に、通知した人の表示名の絵文字を続ける。同じURLの絵文字は先に出るほうで1度だけ数える。
    public var emojisInRow: [CustomEmoji] {
        var seen: Set<URL> = []
        return ((status?.emojisInRow ?? []) + account.displayNameEmojis).filter { seen.insert($0.url).inserted }
    }
}
