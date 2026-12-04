import Foundation

/// プロフィール画面で長押ししてメニューを出すテキスト領域。仕様はdocs/menus.mdの「プロフィールの文章のメニュー」にある。
public enum ProfileTextPart: Hashable, Sendable {
    case displayName
    case note
    /// `Account.fields`の何番目の補足情報か（インデックス）。
    case field(Int)
}

/// 長押しされたテキストから抽出した、コピー・翻訳用の文字列とカスタム絵文字一覧。
public struct ProfileText: Equatable, Sendable {
    /// 書式とリンクを取り除いたプレーンテキスト。カスタム絵文字は`:shortcode:`のまま残し、サーバーが省略表示したURLは元のURL文字列に戻す。空白だけならnil。
    public let text: String?
    /// 補足情報のラベルを`text`と同じ形式にした文字列。補足情報でないか、空白だけならnil。
    public let label: String?
    /// テキスト内に含まれるカスタム絵文字を出現順に並べる。同じURLの絵文字は1度だけ数える。
    public let emojis: [CustomEmoji]

    init(text: RichText, label: RichText? = nil, emojiSources: [RichText]) {
        self.text = Self.plain(text)
        self.label = label.flatMap(Self.plain)
        var seen: Set<URL> = []
        emojis = emojiSources.flatMap(\.blocks).flatMap(\.inlines).compactMap { inline in
            if case .emoji(let emoji) = inline, seen.insert(emoji.url).inserted { emoji } else { nil }
        }
    }

    /// 相手のプロフィールに書いた、自分にしか見えないメモ。サーバーは整形しないので、書いたままの文字列を返す。`:`で囲まれた語も絵文字としては解釈しない。
    public static func privateNote(_ note: String) -> ProfileText {
        ProfileText(text: .plain(note, emojis: []), emojiSources: [])
    }

    private static func plain(_ text: RichText) -> String? {
        let plain = text.copiedText
        return plain.allSatisfy(\.isWhitespace) ? nil : plain
    }
}

extension Account {
    /// プロフィール画面に表示する`part`のテキスト情報を返す。補足情報のインデックスが範囲外ならnil。
    /// 補足情報では値をコピーと翻訳に、ラベルをラベルのコピーに渡し、絵文字はラベルと値の両方から収集する。
    public func profileText(_ part: ProfileTextPart) -> ProfileText? {
        switch part {
        case .displayName:
            let name = RichText.plain(displayNameOrUsername, emojis: emojis)
            return ProfileText(text: name, emojiSources: [name])
        case .note:
            let note = RichText.profileNote(note, emojis: emojis)
            return ProfileText(text: note, emojiSources: [note])
        case .field(let index):
            guard fields.indices.contains(index) else { return nil }
            let field = fields[index]
            let label = RichText.plain(field.name, emojis: emojis)
            let value = RichText.profileField(field.value, emojis: emojis)
            return ProfileText(text: value, label: label, emojiSources: [label, value])
        }
    }
}
