import Foundation
import SciaCore
import UIKit

/// プロフィールの先頭に置く、アカウントの情報とタイムラインの切り替え（`ProfileHeaderView`）の状態。
/// フォローの操作は、選択すると次の状態へ進めるだけにし、サーバーには送らない。
enum ProfileHeaderCatalog {
    private typealias Fixtures = CatalogFixtures

    private static let fullAccount = Fixtures.account(
        displayName: "カタログのアカウント",
        acct: "catalog",
        header: Fixtures.imageURL(width: 1_500, height: 500, color: .systemIndigo),
        note: "<p>自己紹介の文。複数の行にわたるときの折り返しと、<a href=\"https://example.com/tags/scia\">#scia</a> のようなリンクを確かめる。</p>",
        fields: [
            Account.Field(name: "Webサイト", value: "<a href=\"https://example.com\">example.com</a>", verifiedAt: .now),
            Account.Field(name: "場所", value: "東京"),
            // サーバーが30字で省略した形のURL。補足情報では全体を出して折り返し、確認済みのチェックマークは末尾に付く。
            Account.Field(
                name: "長いリンク",
                value: "<a href=\"https://example.com/users/catalog/very/long/path/to/the/page\"><span class=\"invisible\">https://</span><span class=\"ellipsis\">example.com/users/catalog/very</span><span class=\"invisible\">/long/path/to/the/page</span></a>",
                verifiedAt: .now
            ),
        ]
    )

    /// 引っ越したアカウント。アバターとヘッダー画像は色付きのものを渡し、グレースケールで描かれるかを見る。
    private static func movedAccount(to target: Account) -> Account {
        Fixtures.account(
            displayName: "カタログのアカウント",
            acct: "catalog@old.example",
            avatar: Fixtures.imageURL(width: 200, height: 200, color: .systemOrange),
            header: Fixtures.imageURL(width: 1_500, height: 500, color: .systemIndigo),
            note: "<p>Relocated to <a href=\"https://new.example/@catalog\">@catalog</a></p>",
            moved: target
        )
    }

    /// 固定された投稿の棚に並べる、形の違うカード。長い本文、添付ファイル付き、閲覧注意の警告、閲覧注意の添付ファイル、短い本文。
    private static let pinnedStatuses: [Status] = {
        func status(_ id: String, _ content: String, spoilerText: String = "", media: [MediaAttachment] = [], sensitive: Bool = false, daysAgo: Double) -> Status {
            Status(
                id: "pinned-\(id)",
                createdAt: Date(timeIntervalSince1970: 1_790_000_000 - daysAgo * 86_400),
                account: fullAccount,
                content: content,
                spoilerText: spoilerText,
                url: nil,
                mediaAttachments: media,
                sensitive: sensitive,
                pinned: true
            )
        }
        return [
            status("long", "<p>固定された投稿の本文が長いときは、5行で切って末尾を省く。カードの高さは一番背の高いカードに揃うので、短い本文のカードも同じ高さになる。ここから先は省かれる部分の文。ここから先は省かれる部分の文。</p>", daysAgo: 1),
            status("media", "<p>添付ファイルのある投稿は、本文の右に小さく出す。<a href=\"https://example.com\">example.com</a></p>", media: [Fixtures.attachment("pinned-media", width: 1_200, height: 800, color: .systemOrange)], daysAgo: 30),
            status("warning", "<p>警告の下の本文。カードには出さない。</p>", spoilerText: "閲覧注意の警告の文", media: [Fixtures.attachment("pinned-warning", width: 800, height: 800)], daysAgo: 120),
            status("sensitive", "<p>添付ファイルだけを閲覧注意にした投稿。カードではぼかして目のアイコンを出す。</p>", media: [Fixtures.attachment("pinned-sensitive", width: 800, height: 800, color: .systemRed, blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj")], sensitive: true, daysAgo: 400),
            status("short", "<p>短い本文</p>", daysAgo: 800),
        ]
    }()

    /// 固定された投稿の棚に並べる、種類と数の違う添付ファイル。
    private static let pinnedMediaStatuses: [Status] = {
        func status(_ id: String, _ content: String, media: [MediaAttachment], daysAgo: Double) -> Status {
            Status(
                id: "pinned-media-\(id)",
                createdAt: Date(timeIntervalSince1970: 1_790_000_000 - daysAgo * 86_400),
                account: fullAccount,
                content: content,
                spoilerText: "",
                url: nil,
                mediaAttachments: media,
                pinned: true
            )
        }
        return [
            status("three", "<p>4枚の画像。3枚まで重ねる。</p>", media: [
                Fixtures.attachment("pinned-three-1", width: 1_200, height: 800, color: .systemOrange, description: "代替テキスト"),
                Fixtures.attachment("pinned-three-2", width: 800, height: 1_200, color: .systemTeal),
                Fixtures.attachment("pinned-three-3", width: 800, height: 800, color: .systemPink),
                Fixtures.attachment("pinned-three-4", width: 800, height: 800, color: .systemYellow),
            ], daysAgo: 2),
            status("video", "<p>動画</p>", media: [Fixtures.attachment("pinned-video", type: .video, width: 1_920, height: 1_080, color: .systemIndigo)], daysAgo: 3),
            status("gifv", "<p>GIF</p>", media: [Fixtures.attachment("pinned-gifv", type: .gifv, width: 800, height: 800, color: .systemGreen)], daysAgo: 4),
            status("audio", "<p>音声</p>", media: [Fixtures.attachment("pinned-audio", type: .audio, width: 800, height: 800, blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj")], daysAgo: 5),
            status("unknown", "<p>種類の分からないファイル</p>", media: [Fixtures.attachment("pinned-unknown", type: .unknown("binary"), width: 800, height: 800, hasPreview: false)], daysAgo: 6),
        ]
    }()

    /// サーバーのフィルターに一致した、添付ファイル付きの投稿。1つ目は警告、2つ目は2つのフィルターの警告、3つ目は添付ファイルのぼかし。
    private static let filteredStatuses: [Status] = [
        ("warn", ["ネタバレ"], FilterResult.Action.warn, UIColor.systemRed),
        ("warn-two", ["ネタバレ", "そば・うどん"], .warn, .systemGreen),
        ("blur", ["写真"], .blur, .systemBlue),
    ].map { id, titles, action, color in
        Status(
            id: "filtered-\(id)",
            createdAt: Date(timeIntervalSince1970: 1_790_000_000),
            account: fullAccount,
            content: "<p>フィルターに一致した投稿の本文。警告のときは棚に出さない。</p>",
            spoilerText: "",
            url: nil,
            mediaAttachments: [Fixtures.attachment("filtered-\(id)", width: 800, height: 800, color: color)],
            filtered: titles.map { FilterResult(filter: FilterResult.Filter(id: "\(id)-\($0)", title: $0, context: [.account], filterAction: action)) }
        )
    }

    /// 3行に収まらない自己紹介。「さらに表示」を選択すると、その場で全文に広がる。
    private static let featuredTags: [FeaturedTag] = [
        FeaturedTag(id: "1", name: "nowplaying", statusesCount: 1_234),
        FeaturedTag(id: "2", name: "猫写真", statusesCount: 312),
        FeaturedTag(id: "3", name: "とても長いハッシュタグの名前で画面の幅を超えてしまうもの", statusesCount: 0),
        FeaturedTag(id: "4", name: "scia", statusesCount: 5),
    ]

    private static let endorsedAccounts: [Account] = [
        Fixtures.account(displayName: "アリス", acct: "alice"),
        Fixtures.account(displayName: "とても長い表示名で名前の欄に入りきらない人", acct: "a_very_long_username@a.very.long.server.name.example"),
        Fixtures.account(displayName: "", acct: "noname@remote.example"),
        Fixtures.account(displayName: "ボブ", acct: "bob@remote.example", avatar: nil),
    ]

    private static let longNoteAccount = Fixtures.account(
        displayName: "長い自己紹介のアカウント",
        acct: "long@remote.example",
        header: Fixtures.imageURL(width: 1_500, height: 500, color: .systemOrange),
        note: "<p>1段落目。自己紹介が長いときは3行で切り、「さらに表示」でその場で全文に広げる。</p><p>2段落目。ここから先は、切ったときには見えない。</p><p>3段落目。広げると、下の内容だけが下がり、上の棚は動かない。</p>",
        fields: [
            Account.Field(name: "Webサイト", value: "<a href=\"https://example.com\">example.com</a>", verifiedAt: .now),
            Account.Field(name: "場所", value: "東京"),
            Account.Field(name: "好きなもの", value: "写真"),
        ]
    )

    @MainActor
    static func states() -> [CatalogState] {
        [
            CatalogState(title: "自分用の長い表示名とアニメーション停止") {
                let suite = "net.mizle.scia.catalog.userDisplay"
                guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("カタログのUserDefaultsを作れない") }
                defaults.removePersistentDomain(forName: suite)
                let settings = AppSettings(defaults: defaults)
                let account = Fixtures.account(displayName: "元の名前", acct: "alice@example.com")
                do {
                    try settings.userDisplays.save(.init(name: "自分が覚えている長い表示名・折り返しても設定への入口が読める", stopsAnimation: true), for: account, in: settings)
                } catch { preconditionFailure("カタログの設定を保存できない") }
                return header(account, .following, settings: settings)
            },
            CatalogState(title: "引っ越したアカウント（フォローしていないのでボタンなし、グレースケールのアバターとヘッダー画像）") {
                header(movedAccount(to: Fixtures.account(displayName: "新しいアカウント", acct: "catalog@new.example")), .moved)
            },
            CatalogState(title: "引っ越したアカウントをフォロー中で、引っ越し先の名前とハンドルが長い") {
                header(
                    movedAccount(to: Fixtures.account(
                        displayName: "とても長い表示名で名前の欄に入りきらない引っ越し先のアカウント",
                        acct: "a_very_long_username_after_moving@a.very.long.server.name.example",
                        avatar: Fixtures.imageURL(width: 200, height: 200, color: .systemPink)
                    )),
                    .following
                )
            },
            CatalogState(title: "引っ越したアカウントで、自分用の表示も変えている（引っ越しのカードが上）") {
                let suite = "net.mizle.scia.catalog.movedUserDisplay"
                guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("カタログのUserDefaultsを作れない") }
                defaults.removePersistentDomain(forName: suite)
                let settings = AppSettings(defaults: defaults)
                let account = movedAccount(to: Fixtures.account(displayName: "新しいアカウント", acct: "catalog@new.example"))
                do {
                    try settings.userDisplays.save(.init(name: "自分が覚えている名前", stopsAnimation: true), for: account, in: settings)
                } catch { preconditionFailure("カタログの設定を保存できない") }
                return header(account, .moved, settings: settings)
            },
            CatalogState(title: "フォローしていない（ヘッダー画像、自己紹介、確認済みのリンク）") { header(fullAccount, .notFollowing(locked: false)) },
            CatalogState(title: "フォローしていない承認制のアカウント") {
                header(Fixtures.account(acct: "locked", note: "<p>承認制</p>", locked: true), .notFollowing(locked: true))
            },
            CatalogState(title: "フォローの承認を待っている") { header(Fixtures.account(acct: "locked", locked: true), .requested) },
            CatalogState(title: "フォロー中で、フォローされている") { header(fullAccount, .following, followedBy: true) },
            CatalogState(title: "明るいヘッダー画像で、フォローされている（「フォローされています」の読みやすさ）") {
                header(Fixtures.account(acct: "bright", header: Fixtures.imageURL(width: 1_500, height: 500, color: .white)), .notFollowing(locked: false), followedBy: true)
            },
            CatalogState(title: "ヘッダー画像なしで、承認制のアカウントにフォローされている") {
                // ヘッダー画像を設定していないアカウントには透明な画像が返り、背景色が見える。読めない画像を渡して、同じ見え方にする。
                header(Fixtures.account(acct: "locked", header: URL(string: "data:image/png;base64,"), locked: true), .notFollowing(locked: true), followedBy: true)
            },
            CatalogState(title: "フォローを変えている途中") { header(fullAccount, .following, isChangingFollow: true) },
            CatalogState(title: "関係を読み込む前") { header(fullAccount, .unknown) },
            CatalogState(title: "関係を読み込むのが長引いている（ボタンの中のインジケータ）") { header(fullAccount, .unknown, showsRelationshipActivity: true) },
            CatalogState(title: "関係を読み込めなかった（再試行をタップすると再読み込みする途中になる）") { header(fullAccount, .loadFailed) },
            CatalogState(title: "読み込めなかった関係を再読み込みしている途中") { header(fullAccount, .loadFailed, isReloadingRelationship: true) },
            CatalogState(title: "自分（ボタンなし）、ヘッダー画像・自己紹介・補足情報・アバターなし") {
                header(Fixtures.account(acct: "me", avatar: nil), .myself)
            },
            CatalogState(title: "ほかのサーバーのbot") {
                header(Fixtures.account(displayName: "ほかのサーバーのbot", acct: "bot@remote.example", bot: true), .notFollowing(locked: false))
            },
            CatalogState(title: "折り返す長いハンドルの、承認制のbot") {
                header(
                    Fixtures.account(displayName: "長いハンドル", acct: "a_very_long_username_for_wrapping@a.very.long.server.name.example", locked: true, bot: true),
                    .notFollowing(locked: true)
                )
            },
            CatalogState(title: "1文字のハンドル（ヒット領域の幅は44pt）") {
                header(Fixtures.account(displayName: "短いハンドル", acct: "_"), .notFollowing(locked: false))
            },
            CatalogState(title: "メディアのタブ、角丸のアバター") { header(fullAccount, .following, tab: .media, avatarShape: .roundedSquare) },
            CatalogState(title: "固定された投稿の棚（長い本文、添付ファイル、閲覧注意の警告、閲覧注意の添付ファイル、短い本文）") {
                header(fullAccount, .following, pinned: pinnedStatuses)
            },
            CatalogState(title: "注目のハッシュタグと紹介しているユーザー、固定された投稿（長い名前、多い投稿の数、すべて見る）") {
                header(fullAccount, .following, pinned: pinnedStatuses, featuredTags: featuredTags, endorsements: endorsedAccounts, hasMoreEndorsements: true)
            },
            CatalogState(title: "注目のハッシュタグが1つだけで、紹介しているユーザーなし") {
                header(fullAccount, .following, featuredTags: Array(featuredTags.prefix(1)))
            },
            CatalogState(title: "紹介しているユーザーが1人だけで、注目のハッシュタグなし") {
                header(fullAccount, .following, endorsements: Array(endorsedAccounts.prefix(1)))
            },
            CatalogState(title: "固定された投稿の添付ファイル（4枚、動画、GIF、音声、種類の分からないファイル）") {
                header(fullAccount, .following, pinned: pinnedMediaStatuses)
            },
            CatalogState(title: "固定された投稿が1件") { header(fullAccount, .following, pinned: Array(pinnedStatuses.prefix(1))) },
            CatalogState(title: "フィルターに一致した固定された投稿（1つ目が警告、2つ目が2つのフィルターの警告、3つ目がぼかし）") {
                header(fullAccount, .following, pinned: filteredStatuses)
            },
            CatalogState(title: "3行に収まらない自己紹介と補足情報3つ、ほかのサーバー（「さらに表示」で広がる）") {
                header(longNoteAccount, .notFollowing(locked: false))
            },
            CatalogState(title: "自分にしか見えないメモ（自己紹介と補足情報のカードの間）") {
                header(fullAccount, .following, privateNote: "前にオフ会で会った人")
            },
            CatalogState(title: "長いメモで、自己紹介なし（改行と折り返し）") {
                header(
                    Fixtures.account(acct: "memo@remote.example"),
                    .notFollowing(locked: false),
                    privateNote: "1行目。メモは書いたままの平文で、リンクやメンションにしない。https://example.com @catalog #scia\n2行目。長いメモは省かずに全文を出し、幅に合わせて折り返す。ここから先も折り返して続く文。"
                )
            },
            CatalogState(title: "投稿の絞り込みを変えた（返信を含む）") {
                header(fullAccount, .following, postsFilter: ProfilePostsFilter(showsReplies: true, showsBoosts: true))
            },
        ]
    }

    /// カードの色を確かめるアカウント。リンクの色を見比べるため、自己紹介にハッシュタグとメンションとURLを、補足情報に確認済みと確認していないリンクを入れる。
    /// 自己紹介は3行に収まらない長さにし、画面のティントカラーで描く「さらに表示」も出す。
    /// ヘッダー画像は、どの色でも同じものを1回だけ作る。状態ごとに画像を描いてJPEGに書き出すと、32のヘッダーの分だけ開くのが重くなるため。
    private static let accentBanner = Fixtures.imageURL(width: 600, height: 200, color: .systemGray4)

    private static func accentAccount(avatar: URL?) -> Account {
        Fixtures.account(
            displayName: "カードの色",
            acct: "accent@remote.example",
            avatar: avatar,
            header: accentBanner,
            note: "<p>本文の中の<a href=\"https://example.com/tags/scia\">#scia</a>と<a href=\"https://example.com/@catalog\">@catalog</a>、<a href=\"https://example.com\">example.com</a>の色。</p><p>2段落目。3行に収まらないので、「さらに表示」が出る。</p><p>3段落目。</p>",
            fields: [
                Account.Field(name: "確認済みのリンク", value: "<a href=\"https://example.com\">example.com</a>", verifiedAt: .now),
                Account.Field(name: "確認していないリンク", value: "<a href=\"https://example.org\">example.org</a>"),
                Account.Field(name: "文字だけ", value: "東京"),
            ]
        )
    }

    /// カードの色を確かめるアバターの色。
    static let accentColors: [(name: String, color: UIColor)] = [
        ("オレンジ", UIColor(red: 1, green: 0.55, blue: 0, alpha: 1)),
        ("黄色", UIColor(red: 1, green: 0.85, blue: 0.1, alpha: 1)),
        ("赤", UIColor(red: 0.85, green: 0.1, blue: 0.15, alpha: 1)),
        ("淡い桃色", UIColor(red: 1, green: 0.75, blue: 0.8, alpha: 1)),
        ("紫", UIColor(red: 0.4, green: 0.25, blue: 1, alpha: 1)),
        ("青", UIColor(red: 0, green: 0.45, blue: 1, alpha: 1)),
        ("紺", UIColor(red: 0.05, green: 0.1, blue: 0.35, alpha: 1)),
        ("青緑", UIColor(red: 0.1, green: 0.6, blue: 0.58, alpha: 1)),
        ("緑", UIColor(red: 0.2, green: 0.7, blue: 0.3, alpha: 1)),
        ("茶色", UIColor(red: 0.45, green: 0.3, blue: 0.2, alpha: 1)),
        ("白（灰色のテーマ）", UIColor(white: 1, alpha: 1)),
        ("灰色（灰色のテーマ）", UIColor(white: 0.5, alpha: 1)),
        ("黒（灰色のテーマ）", UIColor(white: 0.05, alpha: 1)),
    ]

    /// カードの色で変わるフォローのボタンの状態。
    static let accentFollowStates: [(name: String, state: FollowState)] = [
        ("していない", .notFollowing(locked: false)),
        ("フォロー中", .following),
        ("リクエスト中", .requested),
        ("自分", .myself),
    ]

    /// アバターの色とフォローの状態を選び、カードの色、文字とリンクの色、フォローのボタン、画面のティントカラーを、ライトとダークで並べる。
    /// 実物と同じく、アバターの画像から色を作り、チューニングの値で付ける。
    /// 組み合わせを全部並べず、選んだ1つだけを出す。ヘッダーを32並べると、Auto Layoutが1つの画面の制約をまとめて解くため、開くのに20秒以上かかったため。
    @MainActor
    static func accentStates() -> [CatalogState] {
        [CatalogState(title: "アバターの色とボタンの状態を選ぶ（上がライト、下がダーク）") { AccentPicker() }]
    }

    /// 選んだ色と状態の、ライトとダークのヘッダーの組。書き出して見比べるときにも使う。
    @MainActor
    static func accentPair(color: UIColor, followState: FollowState) -> UIView {
        // ライトとダークで同じアバターを使い、画像を作るのを1回にする。
        let account = accentAccount(avatar: Fixtures.imageURL(width: 120, height: 120, color: color))
        let stack = UIStackView(arrangedSubviews: [UIUserInterfaceStyle.light, .dark].map { style in
            accentHeader(account, followState: followState, style: style)
        })
        stack.axis = .vertical
        return stack
    }

    /// 色とフォローの状態を選ぶコントロールと、選んだ組み合わせのヘッダーの組。選び直すと、ヘッダーを作り直す。
    private final class AccentPicker: UIStackView {
        private let colorControl = UISegmentedControl()
        private let stateControl = UISegmentedControl(items: ProfileHeaderCatalog.accentFollowStates.map(\.name))
        private var pair: UIView?

        init() {
            super.init(frame: .zero)
            axis = .vertical
            spacing = 12
            // 名前を並べると幅に収まらないので、アバターの色の丸を並べる。
            for (index, entry) in ProfileHeaderCatalog.accentColors.enumerated() {
                let dot = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 18)).image { context in
                    entry.color.setFill()
                    UIColor.separator.setStroke()
                    let path = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 16, height: 16))
                    path.fill()
                    path.stroke()
                }.withRenderingMode(.alwaysOriginal)
                dot.accessibilityLabel = entry.name
                colorControl.insertSegment(with: dot, at: index, animated: false)
            }
            colorControl.selectedSegmentIndex = 0
            stateControl.selectedSegmentIndex = 0
            colorControl.addAction(UIAction { [weak self] _ in self?.select() }, for: .valueChanged)
            stateControl.addAction(UIAction { [weak self] _ in self?.select() }, for: .valueChanged)
            addArrangedSubview(colorControl)
            addArrangedSubview(stateControl)
            select()
        }

        @available(*, unavailable)
        required init(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func select() {
            pair?.removeFromSuperview()
            let entry = ProfileHeaderCatalog.accentColors[colorControl.selectedSegmentIndex]
            let state = ProfileHeaderCatalog.accentFollowStates[stateControl.selectedSegmentIndex]
            let view = ProfileHeaderCatalog.accentPair(color: entry.color, followState: state.state)
            addArrangedSubview(view)
            pair = view
        }
    }

    /// ライトかダークに固定した背景に、カードの色を付けたヘッダーを置く。カタログの画面ではなく、背景にティントカラーを当てる。
    @MainActor
    private static func accentHeader(_ account: Account, followState: FollowState, style: UIUserInterfaceStyle) -> UIView {
        let backdrop = UIView()
        backdrop.overrideUserInterfaceStyle = style
        backdrop.backgroundColor = .systemBackground
        // 自分にしか見えないメモの欄が、色を付けたカードと見分けられるかも見る。自分のプロフィールにも出る。
        let view = header(account, followState, pinned: Array(pinnedStatuses.prefix(2)), privateNote: "自分にしか見えないメモ") { header in
            header.accentOptions = ProfileCardPalette.Options(tuning: AppDependencies.tuning)
            header.onChangeScreenTint = { [weak backdrop] tint in backdrop?.tintColor = tint }
        }
        view.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: backdrop.topAnchor),
            view.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
        ])
        return backdrop
    }

    @MainActor
    private static func header(
        _ account: Account,
        _ followState: FollowState,
        followedBy: Bool = false,
        isChangingFollow: Bool = false,
        isReloadingRelationship: Bool = false,
        showsRelationshipActivity: Bool = false,
        tab: ProfileTab = .posts,
        postsFilter: ProfilePostsFilter = .standard,
        avatarShape: AvatarShape = .circle,
        pinned: [Status] = [],
        featuredTags: [FeaturedTag] = [],
        endorsements: [Account] = [],
        hasMoreEndorsements: Bool = false,
        privateNote: String = "",
        settings: AppSettings = AppDependencies.settings,
        configure: (ProfileHeaderView) -> Void = { _ in }
    ) -> UIView {
        let header = ProfileHeaderView(
            emojiImages: AppDependencies.emojiImages,
            mediaImages: AppDependencies.mediaImages,
            avatarImages: AppDependencies.avatarImages,
            settings: settings
        )
        configure(header)
        var content = ProfileHeaderView.Content(
            account: account,
            followState: followState,
            followedBy: followedBy,
            isChangingFollow: isChangingFollow,
            isReloadingRelationship: isReloadingRelationship,
            showsRelationshipActivity: showsRelationshipActivity,
            tab: tab,
            postsFilter: postsFilter,
            avatar: AvatarAppearance(shape: avatarShape, showsBorder: true, animates: false),
            animatesCustomEmojis: false,
            text: AppearanceSource(settings: AppDependencies.settings).plainText(at: nil),
            isRemote: account.acct.contains("@"),
            privateNote: privateNote,
            avatarDescription: account.avatarDescription,
            headerDescription: account.headerDescription,
            noteLineLimit: ProfileNoteLength.collapsedLineCount,
            usesAvatarAccent: true
        )
        header.apply(content)
        // カタログは読み込み終えた状態を見せるので、タイムラインと一緒に出す部分も出しておく。
        header.setSectionsRevealed(true)
        // 実物と同じく、プロフィールの場所のサーバーのフィルターを当てる。
        let filtering = StatusFiltering(context: .account, myAccountID: nil)
        func items(_ statuses: [Status]) -> [ProfileShelfItem] {
            statuses.map { ProfileShelfItem(status: $0, verdict: filtering.verdict(for: $0), covers: MediaCovers()) }
        }
        header.setPinned(items(pinned), text: content.text)
        _ = header.setFeatured(tags: featuredTags, endorsements: ProfileEndorsementsShelfView.Content(
            accounts: endorsements,
            hasMore: hasMoreEndorsements,
            avatar: AvatarAppearance(shape: avatarShape, showsBorder: true, animates: false),
            animatesCustomEmojis: false,
            text: content.text
        ))
        header.onToggleFollow = { [weak header] _ in
            content = content.replacing(followState: nextFollowState(after: content.followState, locked: account.locked, moved: account.moved != nil))
            header?.apply(content)
        }
        // 再試行を選択したら再読み込みの途中にし、少し待って読めたことにする。
        header.onRetryRelationship = { [weak header] in
            content = content.replacing(isReloadingRelationship: true)
            header?.apply(content)
            Task { @MainActor [weak header] in
                try? await Task.sleep(for: .seconds(1))
                content = content.replacing(followState: .notFollowing(locked: account.locked), isReloadingRelationship: false)
                header?.apply(content)
            }
        }
        header.onSelectTab = { [weak header] tab in
            content = content.replacing(tab: tab)
            header?.apply(content)
        }
        header.onChangePostsFilter = { [weak header] filter in
            content = content.replacing(postsFilter: filter)
            header?.apply(content)
        }
        return header
    }

    /// フォローのボタンを選択したときに進める先。承認制なら承認待ちを挟み、外したら承認制のまま戻す。引っ越したアカウントは、外したらボタンを出さない。
    private static func nextFollowState(after state: FollowState, locked: Bool, moved: Bool) -> FollowState {
        switch state {
        case .notFollowing(locked: true): .requested
        case .notFollowing(locked: false): .following
        case .requested, .following: moved ? .moved : .notFollowing(locked: locked)
        case .myself, .unknown, .loadFailed, .blocked, .moved: state
        }
    }
}

private extension ProfileHeaderView.Content {
    func replacing(followState: FollowState? = nil, isReloadingRelationship: Bool? = nil, tab: ProfileTab? = nil, postsFilter: ProfilePostsFilter? = nil) -> Self {
        Self(
            account: account,
            followState: followState ?? self.followState,
            followedBy: followedBy,
            isChangingFollow: isChangingFollow,
            isReloadingRelationship: isReloadingRelationship ?? self.isReloadingRelationship,
            showsRelationshipActivity: showsRelationshipActivity,
            tab: tab ?? self.tab,
            postsFilter: postsFilter ?? self.postsFilter,
            avatar: avatar,
            animatesCustomEmojis: animatesCustomEmojis,
            text: text,
            isRemote: isRemote,
            privateNote: privateNote,
            avatarDescription: avatarDescription,
            headerDescription: headerDescription,
            noteLineLimit: noteLineLimit,
            usesAvatarAccent: usesAvatarAccent
        )
    }
}
