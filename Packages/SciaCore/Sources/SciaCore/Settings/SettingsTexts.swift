public import Foundation

/// 設定画面と、アカウント画面から開く画面（投稿のデフォルト、フィルター、通知のフィルタリング）に表示する文言。どのUIでも同じ文言を使うため、描画側には直接書かない。
/// 画面のタイトルと行の名前は`SettingsPage`と`SettingsItem`に、外観の項目名は`AppearanceCatalog`と`AppearanceChoice`にある。
public enum SettingsTexts {
    public static let done = String(localized: "完了", bundle: .module, comment: "シートを閉じるボタン。")
    public static let cancel = String(localized: "キャンセル", bundle: .module)
    public static let delete = String(localized: "削除", bundle: .module, comment: "スワイプで表示する削除ボタンと、削除確認アラートのボタン。")
    public static let loadFailed = String(localized: "読み込めませんでした", bundle: .module, comment: "サーバーから読み込めなかったときの、空の画面の見出し。")
    public static let reload = String(localized: "再読み込み", bundle: .module, comment: "サーバーから読み込めなかったときの、空の画面のボタン。")
    public static let createList = String(localized: "リストを作成", bundle: .module, comment: "リストを作るボタン。タブの並びの画面とアカウントの画面のリストで使う。")
    public static let savingDisabled = String(localized: "設定を読み込めなかったため、変更は保存されません。", bundle: .module, comment: "保存した設定が読み込めず、変更を保存しない状態（`AppSettings.isSavingDisabled`）のときに設定トップに表示する。")
    public static let unavailableItem = String(localized: "このバージョンでは使えない項目", bundle: .module, comment: "新しいバージョンで追加された項目を、このバージョンの編集画面に表示するときの名前（docs/settings-storage.md）。")
    public static let unavailableValue = String(localized: "このバージョンでは使えない値", bundle: .module, comment: "新しいバージョンで追加された選択肢が選ばれている設定を、このバージョンで表示するときの名前。")

    public static func count(_ count: Int) -> String {
        String(localized: "\(count)件", bundle: .module, comment: "件数の値。")
    }

    public static func cachedCount(_ count: Int) -> String {
        String(localized: "\(count.formatted())件", bundle: .module, comment: "メディアのキャッシュの件数。ほかの件数と違い、桁区切りを付ける。iOSでは、この件数だけSwiftUIの`Text`に数を埋めて出していて、`Text`が桁区切りを付けていたため。")
    }

    /// 情報の画面。
    public enum About {
        public static func developerModeChanged(isEnabled: Bool) -> String {
            isEnabled ? String(localized: "デバッグメニューをオンにしました", bundle: .module, comment: "ビルドの行を続けてタップしてデバッグメニューを切り替えたときのアラート。") : String(localized: "デバッグメニューをオフにしました", bundle: .module, comment: "ビルドの行を続けてタップしてデバッグメニューを切り替えたときのアラート。")
        }

        public static let copy = String(localized: "コピー", bundle: .module, comment: "ビルドの情報の行の、値をコピーする操作。")
        public static let copyAll = String(localized: "すべてコピー", bundle: .module, comment: "ビルドの情報の行の、すべての行をまとめてコピーする操作。")
    }

    /// 謝辞の画面。
    public enum Acknowledgments {
        public static let website = String(localized: "ウェブサイト", bundle: .module)
        public static let account = String(localized: "アカウント", bundle: .module)
    }

    /// ライセンスの画面。
    public enum Licenses {
        public static let source = String(localized: "配布元", bundle: .module)

        public static func licenseLink(name: String) -> String {
            String(localized: "ライセンス（\(name)）", bundle: .module, comment: "ライセンスの全文を開くリンク。")
        }
    }

    /// アプリのアイコンの画面。
    public enum AppIcon {
        public static let picker = String(localized: "アイコン", bundle: .module, comment: "選択肢を並べるピッカーの名前。ラベルは隠すので、読み上げで使う。")
        public static let failureLead = String(localized: "アイコンを変更できませんでした。", bundle: .module)
        public static let standard = String(localized: "青地に白", bundle: .module, comment: "デフォルトアイコンの名前。")
        public static let light = String(localized: "白地に青", bundle: .module, comment: "白背景のアイコンの名前。")
    }

    /// 表示の画面。
    public enum Display {
        public static let accentColorObscuresSelectedTab = String(localized: "iOS 26.0ではこのカラーを使用すると選択中のタブがほかのタブと区別しにくくなります。iOS 26.1以降での使用を推奨します。", bundle: .module, comment: "iOS 26.0で、選んだアクセントカラーが選択中のタブを見分けにくくするときに、アクセントカラーのセクションの下に出す説明。")
        public static let statusBarTickerUnavailable = String(localized: "このiPhoneでは使えません。", bundle: .module, comment: "ステータスバーの通知を出せない機種で、切り替えの下に出す説明。")
    }

    /// プリセットの画面（docs/preset.md）。
    public enum Presets {
        public static let userHeader = String(localized: "マイプリセット", bundle: .module)
        public static let migratedName = String(localized: "移行した設定", bundle: .module, comment: "プリセット導入前のバージョンの設定を移行したプリセットの名前。")
        public static let followsApp = String(localized: "アプリに従う", bundle: .module, comment: "アカウントに割り当てない選択肢と、割り当てていないアカウントの行の値。")
        public static let app = String(localized: "アプリ", bundle: .module, comment: "プリセットの画面の、アプリのプリセットを選ぶ行。")
        public static let edit = String(localized: "編集", bundle: .module)
        public static let duplicate = String(localized: "複製", bundle: .module)
        public static let createChild = String(localized: "このプリセットをもとに作成", bundle: .module)
        public static let delete = String(localized: "削除", bundle: .module)
        public static let name = String(localized: "名前", bundle: .module)
        public static let parent = String(localized: "もとのプリセット", bundle: .module)
        public static let nameTaken = String(localized: "この名前のプリセットはすでにあります。", bundle: .module)
        public static let duplicateTitle = String(localized: "プリセットを複製", bundle: .module, comment: "複製時に名前を入力するアラートのタイトル。")
        public static let createTitle = String(localized: "新規プリセット", bundle: .module, comment: "もとにして作成するときに名前を入力するアラートのタイトル。")
        public static let create = String(localized: "作成", bundle: .module, comment: "名前を入力するアラートの作成ボタン。")
        /// 作成に失敗したときのアラートを閉じるボタン。
        public static let ok = "OK"
        public static func deleteConfirmTitle(name: String) -> String {
            String(localized: "“\(name)”を削除しますか？", bundle: .module, comment: "削除確認アラートのタイトル。")
        }
        public static func deleteConfirmMessage(parent: String?) -> String {
            guard let parent else { return String(localized: "この操作は取り消せません。", bundle: .module, comment: "削除確認アラートの本文。使用中のアプリやアカウントがあれば`parent`に切り替わることを、なければ取り消せないことを示す。") }
            return String(localized: "このプリセットを使っているアプリとアカウントは、“\(parent)”に切り替わります。", bundle: .module, comment: "削除確認アラートの本文。使用中のアプリやアカウントがあれば`parent`に切り替わることを、なければ取り消せないことを示す。")
        }
        public static let accountsHeader = String(localized: "アカウントごと", bundle: .module, comment: "プリセットの画面の、アカウントごとの行のセクションの見出し。")
        public static func sameAsApp(name: String) -> String {
            String(localized: "アプリと同じ（\(name)）", bundle: .module, comment: "アカウントの選択画面で割り当てない場合の選択肢。選んだときにどの外観になるか分かるよう、アプリのプリセット名を添える。")
        }
        public static let builtInHeader = String(localized: "デフォルトプリセット", bundle: .module, comment: "組み込みのプリセットのセクションの見出し。")
        public static let manage = String(localized: "プリセットを管理", bundle: .module, comment: "プリセットの作成・編集画面を開く行と、その画面のタイトル。")
        public static func editing(name: String) -> String {
            String(localized: "“\(name)”を編集中", bundle: .module, comment: "値を変更する画面のサブタイトル。どのプリセットを編集中かを表示する。")
        }
        public static let duplicateToEdit = String(localized: "複製して変更", bundle: .module, comment: "組み込みプリセットの画面で、複製して編集するための行。")
        public static let deletePreset = String(localized: "プリセットを削除", bundle: .module, comment: "プリセットの画面の、プリセットを削除する行。")
        public static let notInPreset = String(localized: "プリセットに含まれず、どのプリセットでも共通です。", bundle: .module, comment: "「表示」「操作」「作成」の中の、プリセットに含めない設定の情報ボタンを選択して出す説明。")
        public static let notInPresetInfo = String(localized: "プリセットに含まれない設定", bundle: .module, comment: "プリセットに含めない設定の情報ボタンの読み上げ。")
        public static let builtIn = String(localized: "組み込み", bundle: .module, comment: "組み込みのプリセットに添えるロックのアイコンの読み上げ。")
        public static let standardFooter = String(localized: "アプリのデフォルトの値をそのまま使います。", bundle: .module, comment: "「標準」の画面の説明。")
        public static let add = String(localized: "追加", bundle: .module, comment: "プリセットを管理する画面の右上の、新規作成のボタンの名前。")

        /// 組み込みのプリセットを使っているときに値を変え、それを親にしたプリセットを作って切り替えた。
        public static func createdNotice(name: String) -> Notice {
            Notice(id: "settings.presetCreated", kind: .success, title: String(localized: "“\(name)”を作成して切り替えました", bundle: .module))
        }

        public static let moreMenu = String(localized: "その他", bundle: .module, comment: "プリセットを管理する画面の右上のメニューの名前。")
        public static let compare = String(localized: "プリセットを比較", bundle: .module, comment: "2つのプリセットを比較する画面を開く項目と、その画面のタイトル。")
        public static let compareBase = String(localized: "比較元", bundle: .module)
        public static let compareTarget = String(localized: "比較先", bundle: .module)
        public static let noDifferences = String(localized: "違いはありません", bundle: .module, comment: "比較した2つのプリセットで、参照する値が異なる項目がないときの表示。")
        public static let layoutDiffers = String(localized: "並びが異なります", bundle: .module, comment: "並びが異なる項目の行の値。選択すると並び順を比較する画面を開く。")
        public static let postLayoutDiffers = String(localized: "レイアウトが異なります", bundle: .module)
        public static let hidden = String(localized: "非表示", bundle: .module, comment: "並びの画面で、非表示にした項目に添える文字。")
        public static let on = String(localized: "オン", bundle: .module)
        public static let off = String(localized: "オフ", bundle: .module)

        /// 長さの値。`number`は`AppearanceValue.numberText`で書いた数。
        public static func points(_ number: String) -> String {
            "\(number) pt"
        }

        public static func lines(_ number: String) -> String {
            String(localized: "\(number)行", bundle: .module, comment: "行数の値。")
        }

        /// %で表示する割合の値。
        public static func percent(_ number: String) -> String {
            "\(number)%"
        }

        /// 比較した項目のセクション見出しの読み上げ。設定画面の階層をつなぐ。画面上では名前をシェブロンでつないで描画する。
        public static func pathAccessibilityLabel(_ titles: [String]) -> String {
            titles.joinedAsTextList
        }

        public static func fullScreenInAppBrowser(height: String) -> String {
            String(localized: "全画面・\(height)", bundle: .module, comment: "全画面で開くアプリ内Safariの高さの値。シートを下げたときの高さを添える。")
        }

        public static func comparedValues(base: String, compared: String) -> String {
            String(localized: "比較元は\(base)、比較先は\(compared)", bundle: .module, comment: "比較した項目の行の読み上げ文言。")
        }
    }

    /// タブの並びの画面。
    public enum Tabs {
        public static let showsCustomize = String(localized: "メニューに“カスタマイズ”を表示", bundle: .module)
        public static let showsCustomizeFooter = String(localized: "切り替えタブのメニューに、この画面を開く“カスタマイズ”を表示します。", bundle: .module)
    }

    /// メニューやタブの並びを並べ替える画面。
    public enum MenuLayout {
        public static let addSeparator = String(localized: "区切り線を追加", bundle: .module)
        public static let addRowSeparator = String(localized: "横並びを追加", bundle: .module)
        public static let reset = String(localized: "デフォルトの並びに戻す", bundle: .module)
        public static let empty = String(localized: "なし", bundle: .module, comment: "セクションに項目がないときの行。")
        public static let rowGroupHint = String(localized: "メニューで横に並びます。", bundle: .module, comment: "横並びに入る項目の読み上げのヒント。")
        public static let separator = String(localized: "区切り線", bundle: .module, comment: "区切り線の行に出す名前。読み上げにも使う。")
        public static let rowSeparatorAccessibilityLabel = String(localized: "横並びの区切り線", bundle: .module, comment: "横並びの区切り線の行の読み上げ。")
        public static let moveUp = String(localized: "上へ移動", bundle: .module)
        public static let moveDown = String(localized: "下へ移動", bundle: .module)
        public static let moveToTop = String(localized: "一番上へ移動", bundle: .module)
        public static let moveToBottom = String(localized: "一番下へ移動", bundle: .module)
    }

    /// ストレージの画面。
    public enum Storage {
        public static let removeFailureLead = String(localized: "消去できませんでした。", bundle: .module)
        public static let appSizeFooter = String(localized: "このiPhoneに入っているアプリのファイルを合計した大きさです。iPhoneの設定の“Appのサイズ”とは数え方が違い、ずれることがあります。", bundle: .module, comment: "アプリの大きさの行の下に出す説明。")
        public static let measuring = String(localized: "測っています", bundle: .module)
        public static let remove = String(localized: "消去", bundle: .module, comment: "消去確認ダイアログのボタン。")
    }

    /// ストレージのメディアのキャッシュの画面。
    public enum MediaCache {
        public static let loading = String(localized: "読み込んでいます", bundle: .module)
        public static let openFailed = String(localized: "開けませんでした", bundle: .module)
        public static let removedFromCache = String(localized: "キャッシュから削除されていました。", bundle: .module, comment: "開こうとしたファイルが、開く前にキャッシュから消えていたときの理由。")
    }

    /// 投稿の外観と通知の外観の画面。
    public enum Appearance {
        public static func textSection(of text: AppearanceText, isNamed: Bool) -> String {
            isNamed ? String(localized: "\(text.name)の文字", bundle: .module, comment: "テキストの「文字」セクションの見出し。テキストを複数持つコンポーネントではテキストの名前を付ける（docs/appearance.mdの「テキスト」）。") : String(localized: "文字", bundle: .module, comment: "テキストの「文字」セクションの見出し。テキストを複数持つコンポーネントではテキストの名前を付ける（docs/appearance.mdの「テキスト」）。")
        }

        public static func emojiSection(of text: AppearanceText, isNamed: Bool) -> String {
            isNamed ? String(localized: "\(text.name)の絵文字", bundle: .module, comment: "テキストの「絵文字」のセクションの見出し。") : String(localized: "絵文字", bundle: .module, comment: "テキストの「絵文字」のセクションの見出し。")
        }

        public static let layoutSection = String(localized: "レイアウト", bundle: .module, comment: "「外観」の「投稿」のトップの、レイアウトのセクション。決まりはdocs/post-layout.mdの「プリセットとの関係」にある。")
        public static let editLayout = String(localized: "レイアウトを編集", bundle: .module)

        public static let footer = String(localized: "文字の大きさはiPhoneの文字サイズが標準のときの大きさです。本文はiPhoneの文字サイズに合わせて伸び縮みし、ほかの文字は本文との差を保ちます。", bundle: .module, comment: "投稿の外観の、すべてを戻すボタンの下に出す説明。")
        /// 通知の外観の、すべてを戻す行の下に出す説明。「投稿」の画面へのパスは、シェブロンでつないで描く。
        public static var notificationFooter: PathText {
            PathText(path: [SettingsPage.display.title(), SettingsPage.appearance.title()]) { String(localized: "メンションなどの投稿の外観とアバターの列の幅は、\($0)に従います。文字の大きさは投稿の本文との差を保ちます。", bundle: .module) }
        }
        public static let modified = String(localized: "変更あり", bundle: .module, comment: "デフォルトから変えた項目に添えるインジケーターの読み上げ。")
        public static let actualSizeHint = String(localized: "等倍で表示します。", bundle: .module, comment: "プレビュー左下の倍率表示を選択したときの読み上げヒント（等倍でないとき）。")
        public static let fitAllHint = String(localized: "全体を表示します。", bundle: .module, comment: "プレビュー左下の倍率表示を選択したときの読み上げヒント（等倍のとき）。プレビュー全体を領域内に収める。")
        public static let previewHeight = String(localized: "見本の場所の高さ", bundle: .module, comment: "プレビューと項目リストの境界にあるハンドル。")

        /// 余白のボックスの図を閉じているときに並べる、4辺の値。辺の名前と値の組を、上、左、下、右の順に渡す。
        public static func paddingSummary(_ sides: [(name: String, value: Double)]) -> TextLists.ItemList {
            TextLists.items(sides.map { "\($0.name) \(AppearanceValue.numberText($0.value))" })
        }

        public static func paddingSide(_ side: String, value: Double) -> String {
            String(localized: "\(side)、\(AppearanceValue.numberText(value))pt", bundle: .module, comment: "余白のボックスの図の辺の読み上げ。辺の名前（`side`）と値。")
        }

        /// 見本の左下に出す倍率。
        public static func zoomPercent(_ scale: Double) -> String {
            "\(Int((scale * 100).rounded()))%"
        }

        public static let detailItems = String(localized: "詳しい項目", bundle: .module, comment: "画面の最後に置く、普通は触らない細部の項目を開く行。決まりはdocs/appearance.mdの「詳しい項目」にある。")
        public static let pinnedStatusMedia = String(localized: "固定された投稿のメディア", bundle: .module, comment: "投稿のメディアをそのまま描画するコンポーネントの名前。投稿のメディアに従う行の名前に使う。")
        public static let quoteMedia = String(localized: "引用のメディア", bundle: .module)
        public static let editHistoryMedia = String(localized: "編集履歴のメディア", bundle: .module)
        public static let scheduledStatusMedia = String(localized: "予約投稿のメディア", bundle: .module)

        public static let followSection = String(localized: "外観", bundle: .module, comment: "設定カテゴリの画面（プロフィールなど）で、所有者に従う外観項目の行を並べるセクションの見出し。")

        /// 所有者に従う項目の行で名前の下に添える、値を変更する画面への経路。設定カテゴリから始め、名前は括弧で囲まない（プリセット比較の見出しと同じ形式）。
        public static func followPath(_ owner: AppearancePage) -> PathText {
            let display = SettingsPage.display.title()
            let path = switch owner {
            case .global: [display, owner.title]
            case .part, .group: [display, SettingsPage.appearance.title(), owner.title]
            case .quotePart, .quoteBox: [display, SettingsPage.quoteAppearance.title(), owner.title]
            }
            return PathText(path: path)
        }
        public static let customValue = String(localized: "カスタム", bundle: .module, comment: "名前を付けた値から選ぶ項目で、数値を打つ選択肢。")
        public static func followParent(name: String) -> String {
            String(localized: "“\(name)”に従う", bundle: .module, comment: "参照中のプリセットで変更した項目を、親プリセット（`name`）の値に従わせるメニュー項目。選択後も親を変更すれば追従する。")
        }
        public static let revealsAllPartsInThread = String(localized: "スレッドで開いた投稿はすべて表示", bundle: .module, comment: "スレッドで開いた投稿では、非表示設定にしたコンポーネントも表示するかのスイッチ。")
        public static let revealsAllPartsInThreadFooter = String(localized: "表示しない部品も、スレッドで開いた投稿では表示します。", bundle: .module, comment: "`revealsAllPartsInThread`の下に出す説明。")
    }

    /// アプリ内のSafariの高さを選ぶシート。
    public enum InAppBrowserHeight {
        public static let title = String(localized: "アプリ内のSafariの高さ", bundle: .module, comment: "設定の行の名前（「シートの高さ」）と違い、ホームの上に出すので、何のシートかを書く。")
        public static let topInset = String(localized: "上の余白", bundle: .module)
        public static let reset = String(localized: "標準に戻す", bundle: .module)
        public static let footer = String(localized: "シートを上下にドラッグしてリンクを開いたときの高さを調整します。", bundle: .module)
        public static let opensFullScreen = String(localized: "最初から全画面で開く", bundle: .module)
    }

    /// 表示設定を変更したカスタム絵文字の画面。仕様はdocs/animated-custom-emoji.mdの「絵文字ごとの描き方」にある。
    public enum CustomEmojis {
        public static let empty = String(localized: "カスタム絵文字のメニューの“表示”で変更した絵文字が、ここに表示されます。", bundle: .module, comment: "変えた絵文字がないときに出す行。")
    }

    /// 自動翻訳の画面。
    public enum AutoTranslation {
        public static let toggle = String(localized: "自動翻訳", bundle: .module, comment: "自動翻訳を切り替えるスイッチ。")
        public static let target = String(localized: "翻訳先", bundle: .module)

        public static func deviceLanguage(name: String) -> String {
            String(localized: "デバイスの言語（\(name)）", bundle: .module, comment: "翻訳先の選択肢のうち、端末の言語に訳すもの。")
        }

        public static let mode = String(localized: "翻訳モード", bundle: .module)
        public static let standardMode = String(localized: "標準", bundle: .module, comment: "翻訳モードの選択肢のうち、Apple Intelligenceを使わないもの。")
        public static let excludedUsers = String(localized: "自動翻訳しないユーザー", bundle: .module)

        public static func installedHeader(usesSharedModel: Bool) -> String {
            usesSharedModel ? String(localized: "翻訳元", bundle: .module, comment: "端末にある言語のセクションの見出し。Apple Intelligenceのモデルで訳しているときは、言語ごとのダウンロードがないので、訳す元の言語として出す。") : String(localized: "ダウンロード済み", bundle: .module, comment: "端末にある言語のセクションの見出し。Apple Intelligenceのモデルで訳しているときは、言語ごとのダウンロードがないので、訳す元の言語として出す。")
        }

        public static let removeLanguageFooter = PathText(path: [String(localized: "“設定”", bundle: .module), String(localized: "“アプリ”", bundle: .module), String(localized: "“翻訳”", bundle: .module), String(localized: "“言語”", bundle: .module)]) { String(localized: "言語は\($0)で削除できます。", bundle: .module) }

        public static func download(languageName: String) -> String {
            String(localized: "\(languageName)をダウンロード", bundle: .module, comment: "言語をダウンロードするボタンの読み上げ。")
        }

        public static let downloadable = String(localized: "ダウンロード可能な言語", bundle: .module)
    }

    /// アカウントの画面。
    public enum Account {
        public static let announcements = String(localized: "サーバーのお知らせ", bundle: .module)

        public static func unreadAnnouncements(count: Int) -> String {
            String(localized: "未読\(count)件", bundle: .module, comment: "サーバーのお知らせの行の、未読の数。")
        }

        public static let profile = String(localized: "プロフィール", bundle: .module)
        public static let lists = String(localized: "リスト", bundle: .module)
        public static let logOut = String(localized: "ログアウト", bundle: .module)
        public static let noLists = String(localized: "リストはありません", bundle: .module, comment: "リストの画面で、リストがないときの見出し。")
    }

    /// 「アカウントを管理」の画面。
    public enum SignedInAccounts {
        public static let loggedOut = String(localized: "ログアウトされています", bundle: .module, comment: "401が返ったアカウントの、ハンドルの代わりに出す状態。")
        public static let logOut = String(localized: "ログアウト", bundle: .module, comment: "行を左へスワイプして出すボタン。")
    }

    /// アカウント画面の「外観」。Sciaが従う、APIからは変更できないアカウント設定を表示する。項目名はMastodonのウェブの日本語に合わせる。
    public enum AccountAppearance {
        public static let title = String(localized: "外観", bundle: .module)
        public static let mediaDisplay = String(localized: "メディアの表示", bundle: .module)
        public static let expandsSpoilers = String(localized: "閲覧注意としてマークされた投稿を常に展開する", bundle: .module)
        public static let autoplaysAnimations = String(localized: "アニメーションGIFを自動再生する", bundle: .module)
        public static let loadingValue = String(localized: "読み込み中", bundle: .module, comment: "アカウントの設定をまだ読めていないときの、値の代わり。")
        public static let changeOnWeb = String(localized: "ウェブで変更", bundle: .module, comment: "Mastodonのウェブの「外観」の画面を開くボタン。")
        public static let notEditable = String(localized: "これらはMastodonのウェブで設定した外観の好みです。表示設定の値として使用できますが、ウェブ以外から変更することはできません。", bundle: .module, comment: "画面の一番上の説明。値が何か、何に使えるか、ここでは変えられないことを示す。")
    }

    /// 投稿のデフォルトの画面。
    public enum PostingDefaults {
        public static let title = String(localized: "投稿のデフォルト", bundle: .module)
        public static let visibility = String(localized: "公開範囲", bundle: .module)
        public static let quotePolicy = String(localized: "引用できる人", bundle: .module)
        public static let language = String(localized: "言語", bundle: .module)
        public static let languageUnset = String(localized: "サーバーに任せる", bundle: .module, comment: "言語を決めていないときの、言語の行の値。")
        public static let sensitive = String(localized: "メディアを閲覧注意にする", bundle: .module)
        public static let sensitiveFooter = String(localized: "メディアを添付すると、注意書きの欄を開きます。", bundle: .module)
    }

    /// 通知のフィルタリングの画面。
    public enum NotificationFiltering {
        public static let title = String(localized: "通知のフィルタリング", bundle: .module)
        public static let unsupported = String(localized: "このサーバーでは使えません", bundle: .module)
        public static let unsupportedDescription = String(localized: "通知のフィルタリングはMastodon 4.3から使えます。", bundle: .module)
        public static let setDrop = String(localized: "“無視”に設定", bundle: .module, comment: "「無視」にする確認ダイアログのボタン。")
        public static let setFilter = String(localized: "“保留”に設定", bundle: .module, comment: "「無視」にする確認ダイアログで、代わりに「保留」にするボタン。")
        public static let dropMessage = String(localized: "無視した通知は作成されないため、あとから表示できません。“保留”にすると保留中の通知で個別に確認できます。", bundle: .module)
    }

    /// フィルター一覧画面と、フィルターの作成・編集画面。
    public enum Filters {
        public static let title = String(localized: "フィルター", bundle: .module)
        public static let create = String(localized: "フィルターを作成", bundle: .module)
        public static let empty = String(localized: "フィルターはありません", bundle: .module)
        public static let namePlaceholder = String(localized: "名前", bundle: .module)
        public static let contexts = String(localized: "対象", bundle: .module, comment: "フィルターを適用する対象のセクション見出し。")
        public static let action = String(localized: "一致した投稿", bundle: .module, comment: "一致した投稿をどう扱うかを選ぶピッカー。")
        public static let statuses = String(localized: "個別に追加した投稿", bundle: .module, comment: "キーワードではなく投稿を個別に指定して追加した件数の行。")
        public static let deleteFilter = String(localized: "フィルターを削除", bundle: .module)

        public static func editorTitle(isNew: Bool) -> String {
            isNew ? String(localized: "新規フィルター", bundle: .module, comment: "編集画面のタイトル。") : String(localized: "フィルターを編集", bundle: .module, comment: "編集画面のタイトル。")
        }

        public static let discardChanges = String(localized: "変更を破棄", bundle: .module)
        public static let save = String(localized: "保存", bundle: .module)
        public static let saveFailed = String(localized: "フィルターを保存できませんでした", bundle: .module)
        public static let keywordPlaceholder = String(localized: "キーワードまたはフレーズ", bundle: .module)
        public static let wholeWord = String(localized: "単語全体に一致", bundle: .module)
        public static let keywords = String(localized: "キーワード", bundle: .module)
        public static let addKeyword = String(localized: "キーワードを追加", bundle: .module)
        public static let expiry = String(localized: "期限", bundle: .module)

        public static func deleteConfirmation(title: String) -> String {
            String(localized: "フィルター“\(title)”を削除しますか？", bundle: .module, comment: "削除確認アラートのタイトル。")
        }

        public static let deleteFailed = String(localized: "フィルターを削除できませんでした", bundle: .module)
    }

    /// 接続の状態の画面。開発者が見る画面なので、ポーリングなどの用語をそのまま使う。
    public enum Connection {
        public static let server = String(localized: "サーバー", bundle: .module)
        public static let version = String(localized: "バージョン", bundle: .module)
        public static let versionUnknown = String(localized: "読み込めていません", bundle: .module, comment: "サーバーのバージョンをまだ取得できていないときの値。")
        public static let streaming = String(localized: "ストリーミング", bundle: .module)
        public static let rateLimit = String(localized: "レート制限", bundle: .module)

        public static func rateLimitValue(pausedUntil: Date?) -> String {
            pausedUntil.map { String(localized: "\($0.formatted(date: .omitted, time: .standard))まで", bundle: .module, comment: "レート制限の行の値。自動の通信を止めていれば、明ける時刻を出す。") } ?? String(localized: "なし", bundle: .module, comment: "レート制限の行の値。自動の通信を止めていれば、明ける時刻を出す。")
        }

        public static let rateLimitFooter = String(localized: "自動の読み込みを控えています。", bundle: .module)
        public static let disabledFeatures = String(localized: "使っていない機能", bundle: .module)

        /// 使っていない機能の行の値。止めたときのステータスと時刻を出す。
        public static func disabledFeatureValue(statusCode: Int, date: Date) -> String {
            TextLists.attributes(["HTTP \(statusCode)", date.formatted(date: .omitted, time: .shortened)])
        }

        public static func imageTypeTitle(mimeType: String) -> String {
            let format = switch mimeType {
            case "image/heic": "HEIC"
            case "image/heif": "HEIF"
            case "image/avif": "AVIF"
            default: mimeType
            }
            return String(localized: "\(format)の画像を送る", bundle: .module, comment: "サーバーが処理できない画像の形式の行の名前。")
        }

        public static func unprocessableFormatValue(serverVersion: String) -> String {
            TextLists.attributes([
                String(localized: "JPEGで送っています", bundle: .module, comment: "サーバーが処理できない画像形式の行の値。"),
                serverVersion.isEmpty ? String(localized: "バージョン不明", bundle: .module, comment: "サーバーが処理できない画像形式を記録したサーバーのバージョンが分からないとき。") : serverVersion,
            ])
        }

        public static let recentFailures = String(localized: "最近のエラー", bundle: .module)

        public static func failureDetail(date: Date, kind: String) -> String {
            TextLists.attributes([date.formatted(date: .omitted, time: .standard), kind])
        }

        public static let dropped = String(localized: "読めなかった項目", bundle: .module)
        public static let droppedFooter = String(localized: "アプリを起動してからサーバーから届いた内容のうち読めなかった投稿や通知などの数です。", bundle: .module)
    }
}

extension OptionalFeature {
    public var title: String {
        switch self {
        case .markers: String(localized: "既読位置の保存", bundle: .module, comment: "接続の状態の画面の、使っていない機能の行の名前。")
        case .preferences: String(localized: "アカウント設定（公開範囲のデフォルトなど）", bundle: .module, comment: "接続の状態の画面の、使っていない機能の行の名前。")
        case .instanceV2: String(localized: "サーバーの設定（v2）", bundle: .module, comment: "接続の状態の画面の、使っていない機能の行の名前。")
        case .multipleStatuses: String(localized: "リンクカードの取り直し", bundle: .module, comment: "接続の状態の画面の、使っていない機能の行の名前。")
        case .multipleAccounts: String(localized: "メンションされたユーザーのアバター", bundle: .module, comment: "接続の状態の画面の、使っていない機能の行の名前。")
        case .groupedNotifications: String(localized: "通知のまとめ表示", bundle: .module, comment: "接続の状態の画面の、使っていない機能の行の名前。")
        case .notificationFilter: String(localized: "保留中の通知", bundle: .module, comment: "接続の状態の画面の、使っていない機能の行の名前。")
        }
    }
}

extension StreamingSubscription {
    /// - Parameter listTitles: リストのIDから、タブの並びに保存したリストの名前を引く。並びにないリストは名前を出さない。
    public func title(listTitles: [String: String]) -> String {
        switch stream {
        case "user": String(localized: "ホームと通知", bundle: .module, comment: "受信中のタイムラインの画面に出す名前。タブの名前にそろえる。")
        case "public:local": TabItem.local.title
        case "public": TabItem.federated.title
        case "list": list.flatMap { listTitles[$0] }.map { String(localized: "リスト“\($0)”", bundle: .module, comment: "受信中のタイムラインの画面に出す名前。タブの名前にそろえる。") } ?? String(localized: "リスト", bundle: .module, comment: "受信中のタイムラインの画面に出す名前。タブの名前にそろえる。")
        case "hashtag": tag.map { "#\($0)" } ?? String(localized: "ハッシュタグ", bundle: .module, comment: "受信中のタイムラインの画面に出す名前。タブの名前にそろえる。")
        default: stream
        }
    }
}

extension ServerFilter {
    public func rowDetail(now: Date) -> String {
        var parts = [filterAction.title]
        if let expiresAt, expiresAt <= now {
            parts.append(String(localized: "期限切れ", bundle: .module, comment: "フィルターの画面の行に出す、扱いと期限。"))
        } else if let expiresAt {
            parts.append(String(localized: "\(expiresAt.formatted(date: .abbreviated, time: .shortened))まで", bundle: .module, comment: "フィルターの画面の行に出す、扱いと期限。"))
        }
        return parts.joinedAsAttributes
    }
}

extension AppearanceValue.Unit {
    public var title: String? {
        switch self {
        case .ratio, .fontWeight: nil
        case .percent: "%"
        case .lines: String(localized: "行", bundle: .module, comment: "値の欄の数に添える単位。割合には添えない。")
        case .count: String(localized: "個", bundle: .module, comment: "値の欄の数に添える単位。割合には添えない。")
        case .point, .bodyTextOffset, .textOffset: "pt"
        }
    }
}

extension AppearanceValue {
    public var ratioNote: String? {
        switch id {
        case AppearanceCatalog.mediaTallestAspectRatio.id: String(localized: "小さいほど縦長のまま表示", bundle: .module, comment: "割合の項目の、値の向きの説明。割合の意味は項目ごとに違うので、単位ではなく項目で決める。")
        case AppearanceCatalog.mediaWidestAspectRatio.id: String(localized: "大きいほど横長のまま表示", bundle: .module, comment: "割合の項目の、値の向きの説明。割合の意味は項目ごとに違うので、単位ではなく項目で決める。")
        case AppearanceCatalog.quoteIndent.id: String(localized: "1で本文の1文字分", bundle: .module, comment: "割合の項目の、値の向きの説明。割合の意味は項目ごとに違うので、単位ではなく項目で決める。")
        case AppearanceCatalog.linkCardImageWidthRatio.id: String(localized: "画像はカードの高さの正方形より広くならない", bundle: .module, comment: "割合の項目の、値の向きの説明。割合の意味は項目ごとに違うので、単位ではなく項目で決める。")
        default: nil
        }
    }

    public func note(for value: Double) -> String? {
        switch unit {
        case .point, .fontWeight: nil
        case .lines: value == 0 ? String(localized: "表示しない", bundle: .module, comment: "項目の名前の下に出す、今の値の説明。") : nil
        case .count: self == AppearanceCatalog.emojiOnlyLimit && value == 0 ? String(localized: "大きくしない", bundle: .module, comment: "項目の名前の下に出す、今の値の説明。") : nil
        case .ratio, .percent: ratioNote
        case .bodyTextOffset: value == 0 ? String(localized: "標準", bundle: .module, comment: "項目の名前の下に出す、今の値の説明。") : String(localized: "標準\(Self.signedNumberText(value))", bundle: .module, comment: "項目の名前の下に出す、今の値の説明。")
        case .textOffset: value == 0 ? String(localized: "本文と同じ", bundle: .module, comment: "項目の名前の下に出す、今の値の説明。") : String(localized: "本文\(Self.signedNumberText(value))", bundle: .module, comment: "項目の名前の下に出す、今の値の説明。")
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
    public var title: String {
        switch self {
        case .medium: String(localized: "アイコンと名前", bundle: .module, comment: "横に並べる大きさの名前。区切り線の行のメニューの選択肢と、読み上げの値に使う。")
        case .small: String(localized: "アイコンのみ", bundle: .module, comment: "横に並べる大きさの名前。区切り線の行のメニューの選択肢と、読み上げの値に使う。")
        }
    }

    public var rowTitle: String {
        switch self {
        case .medium: String(localized: "横並び", bundle: .module, comment: "横並びの区切り線の行のラベル。前からあるアイコンと名前の横並びは「横並び」のままにし、アイコンだけのときに大きさを添える。")
        case .small: String(localized: "横並び（アイコンのみ）", bundle: .module, comment: "横並びの区切り線の行のラベル。前からあるアイコンと名前の横並びは「横並び」のままにし、アイコンだけのときに大きさを添える。")
        }
    }

    public var capacityTitle: String {
        String(localized: "\(capacity.formatted())個まで", bundle: .module, comment: "区切り線の行のメニューで、選択肢に添える横に並ぶ項目の数。iOSでは、SwiftUIの`Text`に数を埋めて出していて、`Text`がデバイスの数字の書き方で書いていたため、同じにする。")
    }
}

/// 画面階層のパスを含む文。画面上では各階層の名前をシェブロンアイコンでつなぐ。
public struct PathText: Sendable {
    public let before: String
    /// 上の階層から順に並べた名前。
    public let path: [String]
    public let after: String

    /// パスだけの文。
    public init(path: [String]) {
        before = ""
        self.path = path
        after = ""
    }

    /// `sentence`に渡した文字の位置にパスを置いた文。言語で語順が変わっても、文を丸ごと1つの文言にできる。
    public init(path: [String], sentence: (String) -> String) {
        (before, after) = TextLists.split(sentence)
        self.path = path
    }

    /// 読み上げ。各階層の名前を「、」でつなぐ。
    public var accessibilityLabel: String {
        before + path.joinedAsTextList + after
    }
}
