public import Foundation

/// 設定画面と、アカウント画面から開く画面（投稿のデフォルト、フィルター、通知のフィルタリング）に表示する文言。どのUIでも同じ文言を使うため、描画側には直接書かない。
/// 画面のタイトルと行の名前は`SettingsPage`と`SettingsItem`に、外観の項目名は`AppearanceCatalog`と`AppearanceChoice`にある。
public enum SettingsTexts {
    /// シートを閉じるボタン。
    public static let done = "完了"
    public static let cancel = "キャンセル"
    /// スワイプで表示する削除ボタンと、削除確認アラートのボタン。
    public static let delete = "削除"
    /// サーバーから読み込めなかったときの、空の画面の見出し。
    public static let loadFailed = "読み込めませんでした"
    /// サーバーから読み込めなかったときの、空の画面のボタン。
    public static let reload = "再読み込み"
    /// リストを作るボタン。タブの並びの画面とアカウントの画面のリストで使う。
    public static let createList = "リストを作成"
    /// 保存した設定が読み込めず、変更を保存しない状態（`AppSettings.isSavingDisabled`）のときに設定トップに表示する。
    public static let savingDisabled = "設定を読み込めなかったため、変更は保存されません。"
    /// 新しいバージョンで追加された項目を、このバージョンの編集画面に表示するときの名前（docs/settings-storage.md）。
    public static let unavailableItem = "このバージョンでは使えない項目"
    /// 新しいバージョンで追加された選択肢が選ばれている設定を、このバージョンで表示するときの名前。
    public static let unavailableValue = "このバージョンでは使えない値"

    /// 件数の値。
    public static func count(_ count: Int) -> String {
        "\(count)件"
    }

    /// メディアのキャッシュの件数。ほかの件数と違い、桁区切りを付ける。
    /// iOSでは、この件数だけSwiftUIの`Text`に数を埋めて出していて、`Text`が桁区切りを付けていたため。
    public static func cachedCount(_ count: Int) -> String {
        "\(count.formatted())件"
    }

    /// 情報の画面。
    public enum About {
        /// ビルドの行を続けてタップしてデバッグメニューを切り替えたときのアラート。
        public static func developerModeChanged(isEnabled: Bool) -> String {
            isEnabled ? "デバッグメニューをオンにしました" : "デバッグメニューをオフにしました"
        }

        /// ビルドの情報の行の、値をコピーする操作。
        public static let copy = "コピー"
        /// ビルドの情報の行の、すべての行をまとめてコピーする操作。
        public static let copyAll = "すべてコピー"
    }

    /// 謝辞の画面。
    public enum Acknowledgments {
        public static let website = "ウェブサイト"
        public static let account = "アカウント"
    }

    /// ライセンスの画面。
    public enum Licenses {
        public static let source = "配布元"

        /// ライセンスの全文を開くリンク。
        public static func licenseLink(name: String) -> String {
            "ライセンス（\(name)）"
        }
    }

    /// アプリのアイコンの画面。
    public enum AppIcon {
        /// 選択肢を並べるピッカーの名前。ラベルは隠すので、読み上げで使う。
        public static let picker = "アイコン"
        public static let failureLead = "アイコンを変更できませんでした。"
        /// デフォルトアイコンの名前。
        public static let standard = "青地に白"
        /// 白背景のアイコンの名前。
        public static let light = "白地に青"
    }

    /// 表示の画面。
    public enum Display {
        /// iOS 26.0で、選んだアクセントカラーが選択中のタブを見分けにくくするときに、アクセントカラーのセクションの下に出す説明。
        public static let accentColorObscuresSelectedTab = "iOS 26.0ではこのカラーを使用すると選択中のタブがほかのタブと区別しにくくなります。iOS 26.1以降での使用を推奨します。"
        /// ステータスバーの通知を出せない機種で、切り替えの下に出す説明。
        public static let statusBarTickerUnavailable = "このiPhoneでは使えません。"
    }

    /// プリセットの画面（docs/preset.md）。
    public enum Presets {
        public static let userHeader = "マイプリセット"
        /// プリセット導入前のバージョンの設定を移行したプリセットの名前。
        public static let migratedName = "移行した設定"
        /// アカウントに割り当てない選択肢と、割り当てていないアカウントの行の値。
        public static let followsApp = "アプリに従う"
        /// プリセットの画面の、アプリのプリセットを選ぶ行。
        public static let app = "アプリ"
        public static let edit = "編集"
        public static let duplicate = "複製"
        public static let createChild = "このプリセットをもとに作成"
        public static let delete = "削除"
        public static let name = "名前"
        public static let parent = "もとのプリセット"
        public static let nameTaken = "この名前のプリセットはすでにあります。"
        /// 複製時に名前を入力するアラートのタイトル。
        public static let duplicateTitle = "プリセットを複製"
        /// もとにして作成するときに名前を入力するアラートのタイトル。
        public static let createTitle = "新規プリセット"
        /// 名前を入力するアラートの作成ボタン。
        public static let create = "作成"
        /// 作成に失敗したときのアラートを閉じるボタン。
        public static let ok = "OK"
        /// 削除確認アラートのタイトル。
        public static func deleteConfirmTitle(name: String) -> String {
            "“\(name)”を削除しますか？"
        }
        /// 削除確認アラートの本文。使用中のアプリやアカウントがあれば`parent`に切り替わることを、なければ取り消せないことを示す。
        public static func deleteConfirmMessage(parent: String?) -> String {
            guard let parent else { return "この操作は取り消せません。" }
            return "このプリセットを使っているアプリとアカウントは、“\(parent)”に切り替わります。"
        }
        /// プリセットの画面の、アカウントごとの行のセクションの見出し。
        public static let accountsHeader = "アカウントごと"
        /// アカウントの選択画面で割り当てない場合の選択肢。選んだときにどの外観になるか分かるよう、アプリのプリセット名を添える。
        public static func sameAsApp(name: String) -> String {
            "アプリと同じ（\(name)）"
        }
        /// 組み込みのプリセットのセクションの見出し。
        public static let builtInHeader = "デフォルトプリセット"
        /// プリセットの作成・編集画面を開く行と、その画面のタイトル。
        public static let manage = "プリセットを管理"
        /// 値を変更する画面のサブタイトル。どのプリセットを編集中かを表示する。
        public static func editing(name: String) -> String {
            "“\(name)”を編集中"
        }
        /// 組み込みプリセットの画面で、複製して編集するための行。
        public static let duplicateToEdit = "複製して変更"
        /// プリセットの画面の、プリセットを削除する行。
        public static let deletePreset = "プリセットを削除"
        /// 「表示」「操作」「作成」の中の、プリセットに含めない設定の情報ボタンを選択して出す説明。
        public static let notInPreset = "プリセットに含まれず、どのプリセットでも共通です。"
        /// プリセットに含めない設定の情報ボタンの読み上げ。
        public static let notInPresetInfo = "プリセットに含まれない設定"
        /// 組み込みのプリセットに添えるロックのアイコンの読み上げ。
        public static let builtIn = "組み込み"
        /// 「標準」の画面の説明。
        public static let standardFooter = "アプリのデフォルトの値をそのまま使います。"
        /// 新規作成のボタンの読み上げ。
        public static let add = "追加"

        /// 組み込みのプリセットを使っているときに値を変え、それを親にしたプリセットを作って切り替えた。
        public static func createdNotice(name: String) -> Notice {
            Notice(id: "settings.presetCreated", kind: .success, title: "“\(name)”を作成して切り替えました")
        }

        /// プリセットを選ぶ画面の右上のメニューの読み上げ。
        public static let moreMenu = "その他"
        /// 2つのプリセットを比較する画面を開く項目と、その画面のタイトル。
        public static let compare = "プリセットを比較"
        public static let compareBase = "比較元"
        public static let compareTarget = "比較先"
        /// 比較した2つのプリセットで、参照する値が異なる項目がないときの表示。
        public static let noDifferences = "違いはありません"
        /// 並びが異なる項目の行の値。選択すると並び順を比較する画面を開く。
        public static let layoutDiffers = "並びが異なります"
        public static let postLayoutDiffers = "レイアウトが異なります"
        /// 並びの画面で、非表示にした項目に添える文字。
        public static let hidden = "非表示"
        public static let on = "オン"
        public static let off = "オフ"

        /// 長さの値。`number`は`AppearanceValue.numberText`で書いた数。
        public static func points(_ number: String) -> String {
            "\(number) pt"
        }

        /// 行数の値。
        public static func lines(_ number: String) -> String {
            "\(number)行"
        }

        /// %で表示する割合の値。
        public static func percent(_ number: String) -> String {
            "\(number)%"
        }

        /// 比較した項目のセクション見出しの読み上げ。設定画面の階層をつなぐ。画面上では名前をシェブロンでつないで描画する。
        public static func pathAccessibilityLabel(_ titles: [String]) -> String {
            titles.joined(separator: "、")
        }

        /// 全画面で開くアプリ内Safariの高さの値。シートを下げたときの高さを添える。
        public static func fullScreenInAppBrowser(height: String) -> String {
            "全画面・\(height)"
        }

        /// 比較した項目の行の読み上げ文言。
        public static func comparedValues(base: String, compared: String) -> String {
            "比較元は\(base)、比較先は\(compared)"
        }
    }

    /// タブの並びの画面。
    public enum Tabs {
        public static let showsCustomize = "メニューに“カスタマイズ”を表示"
        public static let showsCustomizeFooter = "切り替えタブのメニューに、この画面を開く“カスタマイズ”を表示します。"
    }

    /// メニューやタブの並びを並べ替える画面。
    public enum MenuLayout {
        public static let addSeparator = "区切り線を追加"
        public static let addRowSeparator = "横並びを追加"
        public static let reset = "デフォルトの並びに戻す"
        /// セクションに項目がないときの行。
        public static let empty = "なし"
        /// 横並びに入る項目の読み上げのヒント。
        public static let rowGroupHint = "メニューで横に並びます。"
        /// 区切り線の行に出す名前。読み上げにも使う。
        public static let separator = "区切り線"
        /// 横並びの区切り線の行の読み上げ。
        public static let rowSeparatorAccessibilityLabel = "横並びの区切り線"
        public static let moveUp = "上へ移動"
        public static let moveDown = "下へ移動"
        public static let moveToTop = "一番上へ移動"
        public static let moveToBottom = "一番下へ移動"
    }

    /// ストレージの画面。
    public enum Storage {
        public static let removeFailureLead = "消去できませんでした。"
        /// アプリの大きさの行の下に出す説明。
        public static let appSizeFooter = "このiPhoneに入っているアプリのファイルを合計した大きさです。iPhoneの設定の“Appのサイズ”とは数え方が違い、ずれることがあります。"
        public static let measuring = "測っています"
        /// 消去確認ダイアログのボタン。
        public static let remove = "消去"
    }

    /// ストレージのメディアのキャッシュの画面。
    public enum MediaCache {
        public static let loading = "読み込んでいます"
        public static let openFailed = "開けませんでした"
        /// 開こうとしたファイルが、開く前にキャッシュから消えていたときの理由。
        public static let removedFromCache = "キャッシュから削除されていました。"
    }

    /// 投稿の外観と通知の外観の画面。
    public enum Appearance {
        /// テキストの「文字」セクションの見出し。テキストを複数持つコンポーネントではテキストの名前を付ける（docs/appearance.mdの「テキスト」）。
        public static func textSection(of text: AppearanceText, isNamed: Bool) -> String {
            isNamed ? "\(text.name)の文字" : "文字"
        }

        /// テキストの「絵文字」のセクションの見出し。
        public static func emojiSection(of text: AppearanceText, isNamed: Bool) -> String {
            isNamed ? "\(text.name)の絵文字" : "絵文字"
        }

        /// 「外観」の「投稿」のトップの、レイアウトのセクション。決まりはdocs/post-layout.mdの「プリセットとの関係」にある。
        public static let layoutSection = "レイアウト"
        public static let editLayout = "レイアウトを編集"

        /// 投稿の外観の、すべてを戻すボタンの下に出す説明。
        public static let footer = "文字の大きさはiPhoneの文字サイズが標準のときの大きさです。本文はiPhoneの文字サイズに合わせて伸び縮みし、ほかの文字は本文との差を保ちます。"
        /// 通知の外観の、すべてを戻す行の下に出す説明。「投稿」の画面へのパスは、シェブロンでつないで描く。
        public static var notificationFooter: PathText {
            PathText(before: "メンションなどの投稿の外観とアバターの列の幅は、", path: [SettingsPage.display.title(), SettingsPage.appearance.title()], after: "に従います。文字の大きさは投稿の本文との差を保ちます。")
        }
        /// デフォルトから変えた項目に添えるインジケーターの読み上げ。
        public static let modified = "変更あり"
        /// プレビュー左下の倍率表示を選択したときの読み上げヒント（等倍でないとき）。
        public static let actualSizeHint = "等倍で表示します。"
        /// プレビュー左下の倍率表示を選択したときの読み上げヒント（等倍のとき）。プレビュー全体を領域内に収める。
        public static let fitAllHint = "全体を表示します。"
        /// プレビューと項目リストの境界にあるハンドル。
        public static let previewHeight = "見本の場所の高さ"

        /// 余白のボックスの図を閉じているときに並べる、4辺の値。辺の名前と値の組を、上、左、下、右の順に渡す。
        public static func paddingSummary(_ sides: [(name: String, value: Double)]) -> TextLists.ItemList {
            TextLists.items(sides.map { "\($0.name) \(AppearanceValue.numberText($0.value))" })
        }

        /// 余白のボックスの図の辺の読み上げ。辺の名前（`side`）と値。
        public static func paddingSide(_ side: String, value: Double) -> String {
            "\(side)、\(AppearanceValue.numberText(value))pt"
        }

        /// 見本の左下に出す倍率。
        public static func zoomPercent(_ scale: Double) -> String {
            "\(Int((scale * 100).rounded()))%"
        }

        /// 画面の最後に置く、普通は触らない細部の項目を開く行。決まりはdocs/appearance.mdの「詳しい項目」にある。
        public static let detailItems = "詳しい項目"
        /// 投稿のメディアをそのまま描画するコンポーネントの名前。投稿のメディアに従う行の名前に使う。
        public static let pinnedStatusMedia = "固定された投稿のメディア"
        public static let quoteMedia = "引用のメディア"
        public static let editHistoryMedia = "編集履歴のメディア"
        public static let scheduledStatusMedia = "予約投稿のメディア"

        /// 設定カテゴリの画面（プロフィールなど）で、所有者に従う外観項目の行を並べるセクションの見出し。
        public static let followSection = "外観"

        /// 所有者に従う項目の行で名前の下に添える、値を変更する画面への経路。設定カテゴリから始め、名前は括弧で囲まない（プリセット比較の見出しと同じ形式）。
        public static func followPath(_ owner: AppearancePage) -> PathText {
            let display = SettingsPage.display.title()
            let path = switch owner {
            case .global: [display, owner.title]
            case .part, .group: [display, SettingsPage.appearance.title(), owner.title]
            case .quotePart, .quoteBox: [display, SettingsPage.quoteAppearance.title(), owner.title]
            }
            return PathText(before: "", path: path, after: "")
        }
        /// 名前を付けた値から選ぶ項目で、数値を打つ選択肢。
        public static let customValue = "カスタム"
        /// 参照中のプリセットで変更した項目を、親プリセット（`name`）の値に従わせるメニュー項目。選択後も親を変更すれば追従する。
        public static func followParent(name: String) -> String {
            "“\(name)”に従う"
        }
        /// スレッドで開いた投稿では、非表示設定にしたコンポーネントも表示するかのスイッチ。
        public static let revealsAllPartsInThread = "スレッドで開いた投稿はすべて表示"
        /// `revealsAllPartsInThread`の下に出す説明。
        public static let revealsAllPartsInThreadFooter = "表示しない部品も、スレッドで開いた投稿では表示します。"
    }

    /// アプリ内のSafariの高さを選ぶシート。
    public enum InAppBrowserHeight {
        /// 設定の行の名前（「シートの高さ」）と違い、ホームの上に出すので、何のシートかを書く。
        public static let title = "アプリ内のSafariの高さ"
        public static let topInset = "上の余白"
        public static let reset = "標準に戻す"
        public static let footer = "シートを上下にドラッグしてリンクを開いたときの高さを調整します。"
        public static let opensFullScreen = "最初から全画面で開く"
    }

    /// 表示設定を変更したカスタム絵文字の画面。仕様はdocs/animated-custom-emoji.mdの「絵文字ごとの描き方」にある。
    public enum CustomEmojis {
        /// 変えた絵文字がないときに出す行。
        public static let empty = "カスタム絵文字のメニューの“表示”で変更した絵文字が、ここに表示されます。"
    }

    /// 自動翻訳の画面。
    public enum AutoTranslation {
        /// 自動翻訳を切り替えるスイッチ。
        public static let toggle = "自動翻訳"
        public static let target = "翻訳先"

        /// 翻訳先の選択肢のうち、端末の言語に訳すもの。
        public static func deviceLanguage(name: String) -> String {
            "デバイスの言語（\(name)）"
        }

        public static let mode = "翻訳モード"
        /// 翻訳モードの選択肢のうち、Apple Intelligenceを使わないもの。
        public static let standardMode = "標準"
        public static let excludedUsers = "自動翻訳しないユーザー"

        /// 端末にある言語のセクションの見出し。Apple Intelligenceのモデルで訳しているときは、言語ごとのダウンロードがないので、訳す元の言語として出す。
        public static func installedHeader(usesSharedModel: Bool) -> String {
            usesSharedModel ? "翻訳元" : "ダウンロード済み"
        }

        public static let removeLanguageFooter = PathText(before: "言語は", path: ["“設定”", "“アプリ”", "“翻訳”", "“言語”"], after: "で削除できます。")

        /// 言語をダウンロードするボタンの読み上げ。
        public static func download(languageName: String) -> String {
            "\(languageName)をダウンロード"
        }

        public static let downloadable = "ダウンロード可能な言語"
    }

    /// アカウントの画面。
    public enum Account {
        public static let announcements = "サーバーのお知らせ"

        /// サーバーのお知らせの行の、未読の数。
        public static func unreadAnnouncements(count: Int) -> String {
            "未読\(count)件"
        }

        public static let profile = "プロフィール"
        public static let lists = "リスト"
        public static let logOut = "ログアウト"
        /// リストの画面で、リストがないときの見出し。
        public static let noLists = "リストはありません"
    }

    /// 「アカウントを管理」の画面。
    public enum SignedInAccounts {
        /// 401が返ったアカウントの、ハンドルの代わりに出す状態。
        public static let loggedOut = "ログアウトされています"
        /// 行を左へスワイプして出すボタン。
        public static let logOut = "ログアウト"
    }

    /// アカウント画面の「外観」。Sciaが従う、APIからは変更できないアカウント設定を表示する。項目名はMastodonのウェブの日本語に合わせる。
    public enum AccountAppearance {
        public static let title = "外観"
        public static let mediaDisplay = "メディアの表示"
        public static let expandsSpoilers = "閲覧注意としてマークされた投稿を常に展開する"
        public static let autoplaysAnimations = "アニメーションGIFを自動再生する"
        /// アカウントの設定をまだ読めていないときの、値の代わり。
        public static let loadingValue = "読み込み中"
        /// Mastodonのウェブの「外観」の画面を開くボタン。
        public static let changeOnWeb = "ウェブで変更"
        /// 画面の一番上の説明。値が何か、何に使えるか、ここでは変えられないことを示す。
        public static let notEditable = "これらはMastodonのウェブで設定した外観の好みです。表示設定の値として使用できますが、ウェブ以外から変更することはできません。"
    }

    /// 投稿のデフォルトの画面。
    public enum PostingDefaults {
        public static let title = "投稿のデフォルト"
        public static let visibility = "公開範囲"
        public static let quotePolicy = "引用できる人"
        public static let language = "言語"
        /// 言語を決めていないときの、言語の行の値。
        public static let languageUnset = "サーバーに任せる"
        public static let sensitive = "メディアを閲覧注意にする"
        public static let sensitiveFooter = "メディアを添付すると、注意書きの欄を開きます。"
    }

    /// 通知のフィルタリングの画面。
    public enum NotificationFiltering {
        public static let title = "通知のフィルタリング"
        public static let unsupported = "このサーバーでは使えません"
        public static let unsupportedDescription = "通知のフィルタリングはMastodon 4.3から使えます。"
        /// 「無視」にする確認ダイアログのボタン。
        public static let setDrop = "“無視”に設定"
        /// 「無視」にする確認ダイアログで、代わりに「保留」にするボタン。
        public static let setFilter = "“保留”に設定"
        public static let dropMessage = "無視した通知は作成されないため、あとから表示できません。“保留”にすると保留中の通知で個別に確認できます。"
    }

    /// フィルター一覧画面と、フィルターの作成・編集画面。
    public enum Filters {
        public static let title = "フィルター"
        public static let create = "フィルターを作成"
        public static let empty = "フィルターはありません"
        public static let namePlaceholder = "名前"
        /// フィルターを適用する対象のセクション見出し。
        public static let contexts = "対象"
        /// 一致した投稿をどう扱うかを選ぶピッカー。
        public static let action = "一致した投稿"
        /// キーワードではなく投稿を個別に指定して追加した件数の行。
        public static let statuses = "個別に追加した投稿"
        public static let deleteFilter = "フィルターを削除"

        /// 編集画面のタイトル。
        public static func editorTitle(isNew: Bool) -> String {
            isNew ? "新規フィルター" : "フィルターを編集"
        }

        public static let discardChanges = "変更を破棄"
        public static let save = "保存"
        public static let saveFailed = "フィルターを保存できませんでした"
        public static let keywordPlaceholder = "キーワードまたはフレーズ"
        public static let wholeWord = "単語全体に一致"
        public static let keywords = "キーワード"
        public static let addKeyword = "キーワードを追加"
        public static let expiry = "期限"

        /// 削除確認アラートのタイトル。
        public static func deleteConfirmation(title: String) -> String {
            "フィルター“\(title)”を削除しますか？"
        }

        public static let deleteFailed = "フィルターを削除できませんでした"
    }

    /// 接続の状態の画面。開発者が見る画面なので、ポーリングなどの用語をそのまま使う。
    public enum Connection {
        public static let server = "サーバー"
        public static let version = "バージョン"
        /// サーバーのバージョンをまだ取得できていないときの値。
        public static let versionUnknown = "読み込めていません"
        public static let streaming = "ストリーミング"
        public static let rateLimit = "レート制限"

        /// レート制限の行の値。自動の通信を止めていれば、明ける時刻を出す。
        public static func rateLimitValue(pausedUntil: Date?) -> String {
            pausedUntil.map { "\($0.formatted(date: .omitted, time: .standard))まで" } ?? "なし"
        }

        public static let rateLimitFooter = "自動の読み込みを控えています。"
        public static let disabledFeatures = "使っていない機能"

        /// 使っていない機能の行の値。止めたときのステータスと時刻を出す。
        public static func disabledFeatureValue(statusCode: Int, date: Date) -> String {
            "HTTP \(statusCode)・\(date.formatted(date: .omitted, time: .shortened))"
        }

        /// サーバーが処理できない画像の形式の行の名前。
        public static func imageTypeTitle(mimeType: String) -> String {
            let format = switch mimeType {
            case "image/heic": "HEIC"
            case "image/heif": "HEIF"
            case "image/avif": "AVIF"
            default: mimeType
            }
            return "\(format)の画像を送る"
        }

        /// サーバーが処理できない画像形式の行の値。どのバージョンのサーバーで記録したかを添える。
        public static func unprocessableFormatValue(serverVersion: String) -> String {
            "JPEGで送っています・\(serverVersion.isEmpty ? "バージョン不明" : serverVersion)"
        }

        public static let recentFailures = "最近のエラー"

        /// 最近のエラーの行の、時刻と失敗の種類。
        public static func failureDetail(date: Date, kind: String) -> String {
            "\(date.formatted(date: .omitted, time: .standard))・\(kind)"
        }

        public static let dropped = "読めなかった項目"
        public static let droppedFooter = "アプリを起動してからサーバーから届いた内容のうち読めなかった投稿や通知などの数です。"
    }
}

extension OptionalFeature {
    /// 接続の状態の画面の、使っていない機能の行の名前。
    public var title: String {
        switch self {
        case .markers: "既読位置の保存"
        case .preferences: "アカウント設定（公開範囲のデフォルトなど）"
        case .instanceV2: "サーバーの設定（v2）"
        case .multipleStatuses: "リンクカードの取り直し"
        case .multipleAccounts: "メンションされたユーザーのアバター"
        case .groupedNotifications: "通知のまとめ表示"
        case .notificationFilter: "保留中の通知"
        }
    }
}

extension StreamingSubscription {
    /// 受信中のタイムラインの画面に出す名前。タブの名前にそろえる。
    /// - Parameter listTitles: リストのIDから、タブの並びに保存したリストの名前を引く。並びにないリストは名前を出さない。
    public func title(listTitles: [String: String]) -> String {
        switch stream {
        case "user": "ホームと通知"
        case "public:local": TabItem.local.title
        case "public": TabItem.federated.title
        case "list": list.flatMap { listTitles[$0] }.map { "リスト“\($0)”" } ?? "リスト"
        case "hashtag": tag.map { "#\($0)" } ?? "ハッシュタグ"
        default: stream
        }
    }
}

extension ServerFilter {
    /// フィルターの画面の行に出す、扱いと期限。
    public func rowDetail(now: Date) -> String {
        var parts = [filterAction.title]
        if let expiresAt, expiresAt <= now {
            parts.append("期限切れ")
        } else if let expiresAt {
            parts.append("\(expiresAt.formatted(date: .abbreviated, time: .shortened))まで")
        }
        return parts.joined(separator: "・")
    }
}

extension AppearanceValue.Unit {
    /// 値の欄の数に添える単位。割合には添えない。
    public var title: String? {
        switch self {
        case .ratio, .fontWeight: nil
        case .percent: "%"
        case .lines: "行"
        case .count: "個"
        case .point, .bodyTextOffset, .textOffset: "pt"
        }
    }
}

extension AppearanceValue {
    /// 割合の項目の、値の向きの説明。割合の意味は項目ごとに違うので、単位ではなく項目で決める。
    public var ratioNote: String? {
        switch id {
        case AppearanceCatalog.mediaTallestAspectRatio.id: "小さいほど縦長のまま表示"
        case AppearanceCatalog.mediaWidestAspectRatio.id: "大きいほど横長のまま表示"
        case AppearanceCatalog.quoteIndent.id: "1で本文の1文字分"
        case AppearanceCatalog.linkCardImageWidthRatio.id: "画像はカードの高さの正方形より広くならない"
        default: nil
        }
    }

    /// 項目の名前の下に出す、今の値の説明。
    public func note(for value: Double) -> String? {
        switch unit {
        case .point, .fontWeight: nil
        case .lines: value == 0 ? "表示しない" : nil
        case .count: self == AppearanceCatalog.emojiOnlyLimit && value == 0 ? "大きくしない" : nil
        case .ratio, .percent: ratioNote
        case .bodyTextOffset: value == 0 ? "標準" : "標準\(Self.signedNumberText(value))"
        case .textOffset: value == 0 ? "本文と同じ" : "本文\(Self.signedNumberText(value))"
        }
    }

    /// 値の欄に出す数。整数なら小数点を付けず、そうでなければ小数点以下1桁で出す。
    public static func numberText(_ value: Double) -> String {
        // Intの範囲に収まらない値はIntに変換するとクラッシュするため、小数点以下を省いた書式で文字列化する。レイアウトの長さは範囲チェックなしで読み込むため（docs/settings-storage.md）。
        guard value.rounded() == value else { return String(format: "%.1f", value) }
        return Int(exactly: value).map(String.init) ?? String(format: "%.0f", value)
    }

    private static func signedNumberText(_ value: Double) -> String {
        (value > 0 ? "+" : "−") + numberText(abs(value))
    }
}

extension MenuRowSize {
    /// 横に並べる大きさの名前。区切り線の行のメニューの選択肢と、読み上げの値に使う。
    public var title: String {
        switch self {
        case .medium: "アイコンと名前"
        case .small: "アイコンのみ"
        }
    }

    /// 横並びの区切り線の行のラベル。前からあるアイコンと名前の横並びは「横並び」のままにし、アイコンだけのときに大きさを添える。
    public var rowTitle: String {
        switch self {
        case .medium: "横並び"
        case .small: "横並び（アイコンのみ）"
        }
    }

    /// 区切り線の行のメニューで、選択肢に添える横に並ぶ項目の数。
    /// iOSでは、SwiftUIの`Text`に数を埋めて出していて、`Text`がデバイスの数字の書き方で書いていたため、同じにする。
    public var capacityTitle: String {
        "\(capacity.formatted())個まで"
    }
}

/// 画面階層のパスを含む文。画面上では各階層の名前をシェブロンアイコンでつなぐ。
public struct PathText: Sendable {
    public let before: String
    /// 上の階層から順に並べた名前。
    public let path: [String]
    public let after: String

    /// 読み上げ。各階層の名前を「、」でつなぐ。
    public var accessibilityLabel: String {
        before + path.joined(separator: "、") + after
    }
}
