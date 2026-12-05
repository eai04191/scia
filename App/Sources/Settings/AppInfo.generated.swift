// Config/app-info.jsonからmake app-infoで書き出す。直接編集しない。
import Foundation

enum AppInfo {
    static let privacyPolicy = URL(string: "https://github.com/eai04191/scia/blob/main/PRIVACY.md")
    static let repository = URL(string: "https://github.com/eai04191/scia")
    static let testFlight = URL(string: "https://testflight.apple.com/join/6g69MEf8")
    static let contactEmail = "eai@mizle.net"
    static let contactMastodon = "eai@stellaria.network"

    static let acknowledgmentSections: [AcknowledgmentSection] = [
        AcknowledgmentSection(header: String(localized: "Sciaは次のクライアントから多くの影響を受けています"), items: [
            AcknowledgmentItem(name: "SubwayTooter", github: URL(string: "https://github.com/tateisu/SubwayTooter"), account: "SubwayTooter@mastodon.juggler.jp"),
            AcknowledgmentItem(name: "Metatext", site: URL(string: "https://metabolist.org/"), github: URL(string: "https://github.com/metabolist/metatext")),
            AcknowledgmentItem(name: "iMast", site: URL(string: "https://cinderella-project.github.io/iMast/"), github: URL(string: "https://github.com/cinderella-project/iMast"), account: "imast_ios@mstdn.rinsuki.net"),
            AcknowledgmentItem(name: "DAWN", site: URL(string: "https://noppe.dev/dawn/")),
            AcknowledgmentItem(name: "Mona", account: "MonaApp@mastodon.social"),
            AcknowledgmentItem(name: "twitcle plus"),
            AcknowledgmentItem(name: "Hel1um", site: URL(string: "https://www.tumblr.com/hel1um")),
        ]),
        AcknowledgmentSection(header: String(localized: "Sciaのコードはすべて次のエージェントが書いています"), items: [
            AcknowledgmentItem(name: "Claude Code", site: URL(string: "https://claude.com/product/claude-code")),
            AcknowledgmentItem(name: "Codex", site: URL(string: "https://openai.com/codex/")),
        ]),
    ]

    static let licenses: [LicenseItem] = [
        LicenseItem(
            name: "FediDB",
            license: "CC BY 4.0",
            copyright: "FediDB",
            usage: String(localized: "ログイン画面で表示するサーバーの候補。FediDBのサーバーデータセットからMastodonとその派生サーバーを抽出し、月間アクティブユーザー数が多い順に並べて使用しています。"),
            source: URL(string: "https://fedidb.com/datasets"),
            licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/")
        ),
        LicenseItem(
            name: "gemoji",
            license: "MIT",
            copyright: "Copyright (c) 2019 GitHub, Inc.",
            usage: String(localized: "投稿欄の入力補完でUnicode絵文字を“:+1”や“:thumbsup”のように入力して検索するためのショートコード。"),
            source: URL(string: "https://github.com/github/gemoji"),
            licenseURL: URL(string: "https://github.com/github/gemoji/blob/master/LICENSE")
        ),
        LicenseItem(
            name: "Twemoji",
            license: "CC BY 4.0",
            copyright: "Copyright Twitter, Inc and other contributors",
            usage: String(localized: "設定で“Twemoji”を選んだときに表示する絵文字の画像。SVGをカラーフォント（TrueType、COLR形式）に変換して使用しています。"),
            source: URL(string: "https://github.com/jdecked/twemoji"),
            licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/")
        ),
        LicenseItem(
            name: "Unicode CLDR",
            license: "Unicode License v3",
            copyright: "Copyright © 2015-2024 Unicode, Inc.",
            usage: String(localized: "投稿欄の絵文字検索に使う日本語・英語の名称とキーワード（CLDRの絵文字アノテーション）。"),
            source: URL(string: "https://github.com/unicode-org/cldr-json"),
            licenseURL: URL(string: "https://github.com/unicode-org/cldr-json/blob/48.2.3/LICENSE")
        ),
        LicenseItem(
            name: "Unicode Emoji",
            license: "Unicode License v3",
            copyright: "Copyright © 1991-2026 Unicode, Inc.",
            usage: String(localized: "投稿欄の絵文字ピッカーに並べるUnicode絵文字のリストとカテゴリ（emoji-test.txt）。"),
            source: URL(string: "https://www.unicode.org/emoji/"),
            licenseURL: URL(string: "https://www.unicode.org/license.txt")
        ),
    ]
}
