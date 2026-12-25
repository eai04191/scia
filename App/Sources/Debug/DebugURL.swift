#if DEBUG
import Foundation
import SciaCore

/// `scia-debug://settings/set`で書く値。URLに書いたJSONか、Documents/DebugInjectのファイルの名前。
enum SettingsSetValue: Equatable {
    case json(String)
    case file(String)
}

/// デバッグメニューと同じ操作を、`Tools/run sim ctl '<端末>' openurl 'scia-debug://dummy/images'`のようにURLで呼ぶ。
/// agentがメニューを開いてタップせずに、コマンドで確認の準備をするため。
enum DebugURL: Equatable {
    /// いつものビルドは`scia-debug`、撮影用のビルドは`scia-promo-debug`。project.ymlの`SCIA_DEBUG_URL_SCHEME`を、Info.plistを通して読む。
    static let scheme: String = {
        guard let scheme = Bundle.main.object(forInfoDictionaryKey: "SciaDebugURLScheme") as? String else {
            preconditionFailure("Info.plistにSciaDebugURLSchemeがない")
        }
        return scheme
    }()

    enum CrashKind: String {
        case abort, trap, exception
    }

    /// `scia-debug://crash/next-row?kind=<abort|trap|exception>`で、次に投稿の行を組み立てるときに落ちる。`scia-debug://crash/now?kind=<種類>`で、行と関係なくすぐ落ちる。
    case crash(CrashKind, onNextRow: Bool)
    /// `scia-debug://dummy/<DebugDummyPost.rawValue>`
    case dummy(DebugDummyPost)
    /// `scia-debug://scenario/<イベント>`。撮影モード（`ScenarioMode`）のシナリオのイベントを、ストリーミングで流す。
    case scenario(String)
    /// `scia-debug://unauthorized`。以後のREST APIに401を返させ、トークンが無効になった状態にする。
    case unauthorized
    /// `scia-debug://account?acct=<ハンドル>`で、保存してあるアカウントに切り替える。メニューを触らずに、ほかのサーバーのアカウントで確かめるため。
    /// ハンドルは`user@server`で、先頭の`@`はあってもなくてもよい。セッションがなくても受け付ける。
    case account(acct: String)
    /// `scia-debug://add-account?instance=<サーバー>&token=<アクセストークン>&client_id=<…>&client_secret=<…>`で、サーバーで作ったトークンのアカウントを足して切り替える。
    /// 検証用にローカルで立てたサーバーのアカウントを、ログイン画面を通さずに足すため（`Tools/run add-local-account`）。セッションがなくても受け付ける。
    case addAccount(instance: URL, token: String, clientID: String, clientSecret: String)
    /// `scia-debug://emoji-reaction?name=<絵文字>&count=<数>`で、絵文字のリアクションの数の変化を、ストリーミングの`emoji_reaction`のイベントと同じ経路で当てる。
    /// 対象は、`id=<投稿のID>`がなければ、選んでいるタブで一番上に見えている投稿。`me=1`で自分がしたものにする。`count=0`で、自分もしていなければなくなる。
    /// ほかの人のリアクションが付く、なくなる、数が変わるときの動きを、ほかのアカウントを使わずに確かめるため。サーバーには送らない。
    case emojiReaction(statusID: String?, name: String, count: Int, me: Bool)
    /// `scia-debug://dummy-session`で、通信しないダミーのデータでホームと通知の画面に入る（`DummyServer`）。ログイン画面でも、ログイン済みでも受け付ける。
    case dummySession
    /// `scia-debug://new-window`で、新しいウィンドウを開く。ウィンドウごとのアカウントを、Dockやメニューを触らずに確かめるため。セッションがなくても受け付ける。
    case newWindow
    /// `scia-debug://unreadable`。以後のホームと通知の応答の一部を読めない形に壊し、再読み込みする。
    case unreadable
    /// `scia-debug://status/<ステータスコード>`。以後のREST APIにそのステータスのHTMLのエラーページを返させ、再読み込みする。
    /// `?retry-after=<秒>`を付けると、`Retry-After`ヘッダーも返す。`?target=<経路>`で、REST API（`api`、省略時）のほかの経路にも返させる（`DebugFaults.Target`）。
    /// `scia-debug://status/ok`で戻す。
    case status(Int, retryAfter: Int?, target: DebugFaults.Target)
    case statusCleared
    /// `scia-debug://regenerating/on`で、以後のホームの応答を206（サーバーがホームを作り直している最中）にする。`scia-debug://regenerating/off`で戻す。
    case regenerating(Bool)
    /// `scia-debug://unsupported/<OptionalFeature.rawValue>`。以後その機能のAPIに404のHTMLを返させ、このサーバーにはない機能にする。
    case unsupported(OptionalFeature)
    /// `scia-debug://streaming/offline`で今のストリーミングの接続を切り、以後の接続を失敗させる。`scia-debug://streaming/online`で戻す。
    case streaming(isOnline: Bool)
    /// `scia-debug://download/slow`で、以後の共有や保存のためのダウンロードを、進捗を少しずつ進めながら10秒遅らせる。
    /// `?seconds=<秒>`で遅らせる時間を変える。`scia-debug://download/normal`で戻す。
    case slowDownload(seconds: Double?)
    /// `scia-debug://menu-icons/slow`で、以後の投稿のメニューで、まだ読んでいないユーザーのアバターを3秒遅らせてから読む。
    /// `?seconds=<秒>`で遅らせる時間を変える。`scia-debug://menu-icons/normal`で戻す。
    case slowMenuIcons(seconds: Double?)
    /// `scia-debug://lookup/slow`で、以後のプロフィールを開く操作と、メンションとハンドルのコピーで相手を探すのと、引用、編集、再投稿を始める前の投稿の読み込みを3秒遅らせる。
    /// `?seconds=<秒>`で遅らせる時間を変える。`scia-debug://lookup/normal`で戻す。
    case slowLookups(seconds: Double?)
    /// `scia-debug://upload/slow`で、以後の投稿欄のメディアのアップロードを5秒遅らせる。
    /// `?seconds=<秒>`で遅らせる時間を変える。`scia-debug://upload/normal`で戻す。
    case slowUploads(seconds: Double?)
    /// `scia-debug://notice/progress`で、出たままの「処理中」のチップを、進捗を少しずつ進めながら60秒出す。`?seconds=<秒>`で長さを、`?title=<文言>`で文言を変える。
    /// アプリ全体のアプリ内通知として出すため、画面遷移の途中やオーバースクロールの途中のチップの列の動きを、ダウンロードを用意せずに確かめられる。
    case progressNotice(seconds: Double, title: String?)
    /// `scia-debug://notice/transient?title=<文言>`で、数秒で消えるチップを出す。`&seconds=<秒>`で消えるまでの長さを変える。
    /// 2行に折り返す長い文言の出入りや差し替えを、その文言になる失敗を起こさずに確かめるため。
    case transientNotice(title: String, seconds: Double?)
    /// `scia-debug://media-limits?image-size=<バイト>&image-matrix=<画素>&video-size=<バイト>&video-matrix=<画素>&video-frame-rate=<fps>`。
    /// 投稿欄が使うサーバーのメディアの上限を、指定した項目だけ差し替える。次に投稿欄で書き始めたときから効く。`scia-debug://media-limits/server`で戻す。
    case mediaLimits(MediaLimits?)
    /// `scia-debug://catalog`でコンポーネントカタログを開く。`scia-debug://catalog/<CatalogComponent.rawValue>`なら、そのコンポーネントの状態を並べた画面まで開く。
    case catalog(CatalogComponent?)
    /// `scia-debug://benchmark`でベンチマークの一覧を開く。`scia-debug://benchmark/<Benchmark.id>`なら、そのベンチマークの画面まで開く。
    case benchmark(String?)
    /// `scia-debug://dump`。画面にある要素の名前とフレームを、アプリのDocuments/AgentDump/screen.txtに書き出す。
    /// agentがスクリーンショットを読まずに、タップする座標や今の画面を文字で知るため。
    case dump
    /// `scia-debug://settings/list`。設定のキー、設定の画面での場所、今の値を、アプリのDocuments/AgentDump/settings.txtに書き出す（`SettingsDump`）。
    /// agentが、確認の準備で設定を変えるときに、画面をたどらずにキーを探すため。
    case settingsList
    /// `scia-debug://settings/set?key=<キー>&value=<JSONの値>`。画面で変えたときと同じく、開いているアカウントが読むプリセットに書き、結果と一覧をsettings.txtに書き出す。
    /// `value`の代わりに`file=<ファイル名>`で、`inject`と同じDocuments/DebugInjectに置いたファイルの中身を値にする。`simctl openurl`は2047文字ほどでURLを切るので、長い値（レイアウトなど）はファイルで渡す。
    case settingsSet(key: String, value: SettingsSetValue)
    /// `scia-debug://settings/set-unavailable?key=<キー>&value=<JSONの値>`。`settings/set`と同じく書くが、アプリが読めない値も確かめずに書く。
    /// 新しいバージョンが保存した値の代わりにし、知らない値の表示と編集を確かめるため（docs/settings-storage.md）。`file=<ファイル名>`も`settings/set`と同じく使える。
    case settingsSetUnavailable(key: String, value: SettingsSetValue)
    /// `scia-debug://storage-probe`。ストレージの画面が測る置き場所を、読めるかを含めて、アプリのDocuments/AgentDump/storage.txtに書き出す（`StorageProbe`）。
    case storageProbe
    /// `scia-debug://translation-probe`。翻訳の言語の状態、速度、本文の保持を測り、アプリのDocuments/AgentDump/translation.txtに書き足す（`TranslationProbe`）。
    case translationProbe
    /// `scia-debug://translation/fake`で、自動翻訳をダミーの訳文に替える。`?delay=<ミリ秒>`で訳すのにかける時間を変える（既定は70）。`scia-debug://translation/system`でOSの翻訳に戻す。
    case fakeTranslation(delay: Duration?)
    /// `scia-debug://translation/languages?set=<言語のコードを,で区切る>`で、自動翻訳で訳す言語を置き換える。
    case translationLanguages([String])
    /// `scia-debug://text-benchmark`。画面に出ている本文を、UILabelとTextKit 2で並べる時間を、アプリのDocuments/AgentDump/text-benchmark.txtに書き出す（`TextLayoutBenchmark`）。
    case textBenchmark
    /// `scia-debug://browser?url=<URL>&style=<sheet|fullScreen>`。アプリ内のSafariでURLを開く。実機でアプリ内のSafariのデータを溜めるため。
    /// `style`を省くと、設定の開く場所に従う。
    case browser(URL, style: LinkBrowser?)
    /// `scia-debug://reset`。モーダルビューをすべて閉じ、どのタブも最初の画面に戻して、ホームのタブを選ぶ。
    case reset
    /// `scia-debug://tuning`。チューニングパネルを開く。
    case tuning
    /// `scia-debug://tuning-set?id=<項目のID>&value=<数>`。数のチューニングの値を変える。指でパネルを触れない実機で測るため。
    case tuningSet(id: String, value: Double)
    /// `scia-debug://tuning-set?id=<項目のID>&value=<選択肢のrawValue>`。選択肢のチューニングを選ぶ。
    case tuningChoice(id: String, rawValue: String)
    /// `scia-debug://viewer?index=<n>`。選んでいるタブの、画面のいちばん上に見えている添付ファイル付きの投稿を、n番目（0から）の添付ファイルでビューアに開く。
    /// サムネイルをタップしたのと同じ経路で開く。
    case viewer(index: Int)
    /// `scia-debug://arrivals/hold`で、以後に届いた新着をタイムラインに挿入せずに溜める。`scia-debug://arrivals/release`で、溜まった新着をまとめて挿入する。
    /// ストリーミングはつないだままなので、切断の通知やポーリングでタイムラインが動かない。
    case holdArrivals(Bool)
    /// `scia-debug://autoscroll?distance=<pt>&speed=<pt/秒>`。選んでいるタブのタイムラインを、決まった速さで決まった距離だけ動かす。distanceが負なら上へ戻す。
    /// 指で操作できない検証用の実機で、スクロールの重さ（hitch）を同じ条件で測るため。慣性のない一定の速さで動かすので、指のスクロールとは動きが違う。
    /// `rate=<件/秒>&duration=<秒>`で行数による速さを指定し、`preload=<件数>`でホームの古い投稿を先に読む。
    case autoScroll(AutoScrollPace, preload: Int?)
    /// `scia-debug://emoji-palette/section?index=<n>`。開いている絵文字ピッカーで、n番目（0から。負なら後ろから）のグループのボタンを選択したのと同じく移る。
    /// 指で操作できない検証用の実機で、遠くのグループへ移るときの重さ（hitch）を同じ条件で測るため。
    case emojiPaletteSection(index: Int)
    /// `scia-debug://appearance?json=<パーセントエンコードしたJSON>`。「外観」の「投稿」の選ぶ項目（`AppearanceChoices`）のうち、JSONに書いた項目だけを上書きする。
    /// 例は`{"showsActionBar":false}`。設定のファイルを書き換えられない検証用の実機で、設定を変えて測り比べるため。`scia-debug://appearance?json={}`では何も変わらない。
    case appearance(json: String)
    /// `scia-debug://inject/<home|local|federated|notifications|announcements>?file=<ファイル名>`。アプリのDocuments/DebugInjectに置いたJSONを読み、ストリーミングの新着と同じ経路で流す。
    /// ホーム、ローカル、連合は`Status`の配列、通知は`Notification`の配列、お知らせは`Announcement`の配列で、APIの応答と同じ形で書く。実データにない投稿や通知の見え方を、ログインした端末のまま確かめるため。
    case inject(Tab, file: String)
    /// `scia-debug://compose?text=<本文>&media=<枚数>`。インライン投稿欄で書き始め、本文を渡した文に置き換え、番号を描いた色違いの画像を添付に足す。
    /// どちらも省ける。シミュレーターのクリップボードが使えないときにも、URLを含む本文などを打たずに用意し、ピッカーを操作せずに添付を用意するため。
    /// 本文は打ったときと同じ経路で置き換えるので、末尾の語の補完も出す。画像はペーストと同じ経路で足すので、サーバーに送る。
    /// 撮影モードでは、番号を描いた画像の代わりに、シナリオの写真（`ScenarioScript.draftImages`）を足す。
    /// `&poll=<選択肢を,で区切る>`を付けると、投票の欄を出して選択肢を置き換え、フォーカスは本文に残す。シミュレーターの日本語のキーボードでは、選択肢を打つと変換されて崩れるため。
    case compose(text: String?, mediaCount: Int, pollOptions: [String]? = nil)
    /// `scia-debug://compose/close`。キーボードを閉じて、投稿欄を書いていないときのカプセルに戻す。下書きは残す。
    case composeClose
    /// `scia-debug://compose/open`。下書きを変えずに、カプセルを選択したときと同じく書き始める。開閉の動きを確かめるため。
    case composeOpen
    /// `scia-debug://compose/reply?file=<ファイル名>`。`inject`と同じ置き場所のファイルにある最初の投稿へ、返信を始める。
    /// タイムラインで投稿を探して長押しせずに、長いハンドルの人への返信を作るため。
    case composeReply(file: String)
    /// `scia-debug://compose/insert?text=<本文>&reply=<投稿のID>&quote=<投稿のID>`。共有やクラッシュの報告と同じく、下書きを入れる（docs/compose.mdの「下書きを入れる」）。
    /// 今の呼び出し元は返信先や引用元を渡さないので、IDから投稿を読み込んでラベルを出す動きを確かめるため。
    case composeInsert(text: String, inReplyToID: String?, quotedStatusID: String?)
    /// `scia-debug://profile-edit?note=<自己紹介>&field=<補足情報の内容>&crop=<avatar|header>`。自分のプロフィールの編集を開く。`note`を渡すと、読み込んだあとに自己紹介をその文に置き換えて、
    /// 末尾にキーボードを出す。`field`を渡すと、その内容の補足情報を足して、内容の欄の末尾にキーボードを出す。どちらも、打ったときと同じく末尾の語の補完を出す。
    /// シミュレーターの日本語のキーボードでは半角の`:`や`@`を打てないため、補完を確かめるときに語の先頭を用意する。
    /// `crop`を渡すと、読み込んだあとにダミーの画像でその画像の切り抜きを開く。写真のピッカーで選ばずに切り抜きの画面を確かめるため。
    /// どれも渡さずに開くだけなら、`scia://profile-edit`を使う。
    case profileEdit(note: String?, field: String?, crop: ProfileImage?)
    /// `scia-debug://discomfort-report`。シェイクしたときと同じ、違和感レポートを書く画面を開く。
    case discomfortReport
    /// `scia-debug://symbol-picker`。アイコンのピッカーをシートで開く。選んだら閉じて、選んだアイコンの名前をinfoのログ（`debug symbol picker`）に出す。
    /// アイコンのピッカーを使う画面を通らずに、ピッカーそのものを確かめるため。
    case symbolPicker
    /// `scia-debug://sheet-keyboard`。低い段のシートの中で入力欄にキーボードを出したときの動きを確かめる試作を開く（`SheetKeyboardExperiment`）。
    case sheetKeyboard
    /// `scia-debug://ticker-loop/on`で、ステータスバーの通知を、出る、出ている、消えるを繰り返して出し続ける。`scia-debug://ticker-loop/off`で止める。
    case statusBarTickerLoop(Bool)
    /// `scia-debug://hit-areas/on`で、指を受けるビューの範囲を、すべての画面の上に重ねて出す（`HitAreaOverlay`）。`scia-debug://hit-areas/off`で消す。
    /// セッションがなくても受け付け、ログイン画面にも出す。起動し直すと消える。
    case hitAreas(Bool)

    /// `scia-debug://lists/create?title=<名前>`でリストを作り、`scia-debug://lists/delete?id=<ID>`で消して、リストを再読み込みする。
    /// リストのタブを実物で確かめるのに使う。サーバーのリストを書き換える。
    case createList(title: String)
    case deleteList(id: String)
    /// `scia-debug://marker/<home|notifications>?id=<投稿か通知のID>`で、サーバーの既読位置をそのIDにする。起動し直すと、その位置から読み込む。
    /// 既読位置より新しい投稿が多い起動（大きなギャップ）を実物で作るのに使う。サーバーの既読位置を書き換え、同じアカウントのほかの端末の起動位置も変わる。
    case marker(MarkerTimeline, id: String)
    /// `scia-debug://tags/follow?name=<名前>`でハッシュタグをフォローし、`scia-debug://tags/unfollow?name=<名前>`で外す。メニューから選択したときと同じく、チップを出し、「フォロー中のハッシュタグ」の画面に反映する。
    /// 「フォロー中のハッシュタグ」を実物で確かめるのに使う。サーバーのフォローを書き換える。
    case followTag(name: String)
    case unfollowTag(name: String)

    enum Tab: String {
        case home
        case local
        case federated
        case notifications
        case bookmarks
        case favourites
        case scheduled
        /// サーバーのお知らせ。`Announcement`の配列を、ストリーミングで届いたお知らせとして流す。
        case announcements
    }

    /// 引数を持たないURL。`host`か`host/path`で引く。
    private static let fixed: [String: DebugURL] = [
        "dummy-session": .dummySession,
        "new-window": .newWindow,
        "unauthorized": .unauthorized,
        "unreadable": .unreadable,
        "status/ok": .statusCleared,
        "regenerating/on": .regenerating(true),
        "regenerating/off": .regenerating(false),
        "streaming/offline": .streaming(isOnline: false),
        "streaming/online": .streaming(isOnline: true),
        "download/normal": .slowDownload(seconds: nil),
        "menu-icons/normal": .slowMenuIcons(seconds: nil),
        "lookup/normal": .slowLookups(seconds: nil),
        "upload/normal": .slowUploads(seconds: nil),
        "media-limits/server": .mediaLimits(nil),
        "catalog": .catalog(nil),
        "benchmark": .benchmark(nil),
        "dump": .dump,
        "storage-probe": .storageProbe,
        "settings/list": .settingsList,
        "translation-probe": .translationProbe,
        "translation/system": .fakeTranslation(delay: nil),
        "text-benchmark": .textBenchmark,
        "reset": .reset,
        "compose/close": .composeClose,
        "compose/open": .composeOpen,
        "discomfort-report": .discomfortReport,
        "tuning": .tuning,
        "sheet-keyboard": .sheetKeyboard,
        "symbol-picker": .symbolPicker,
        "ticker-loop/on": .statusBarTickerLoop(true),
        "ticker-loop/off": .statusBarTickerLoop(false),
        "hit-areas/on": .hitAreas(true),
        "hit-areas/off": .hitAreas(false),
        "arrivals/hold": .holdArrivals(true),
        "arrivals/release": .holdArrivals(false),
    ]

    init?(_ url: URL) {
        guard url.scheme == Self.scheme, let host = url.host() else { return nil }
        let path = url.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let fixed = Self.fixed[path.isEmpty ? host : "\(host)/\(path)"] {
            self = fixed
            return
        }
        let last = url.lastPathComponent
        let parsed: DebugURL? = switch host {
        case "dummy": DebugDummyPost(rawValue: last).map { .dummy($0) }
        case "account": Self.query("acct", in: url).map { .account(acct: $0) }
        case "add-account": Self.addAccount(url)
        case "emoji-reaction": Self.emojiReaction(url)
        case "scenario": .scenario(last)
        case "unsupported": OptionalFeature(rawValue: last).map { .unsupported($0) }
        case "catalog": CatalogComponent(rawValue: last).map { .catalog($0) }
        case "benchmark": .benchmark(last)
        case "status": Self.status(url)
        case "crash": Self.crash(url)
        case "download": Self.slowDownload(url)
        case "menu-icons": Self.slowMenuIcons(url)
        case "lookup": Self.slowLookups(url)
        case "translation": Self.translation(url)
        case "upload": Self.slowUploads(url)
        case "notice": Self.notice(url)
        case "media-limits": Self.mediaLimits(url)
        case "viewer": Self.viewer(url)
        case "autoscroll": Self.autoScroll(url)
        case "emoji-palette" where last == "section": Int(Self.query("index", in: url) ?? "").map { .emojiPaletteSection(index: $0) }
        case "appearance": Self.query("json", in: url).map { .appearance(json: $0) }
        case "inject": Self.inject(url)
        case "lists": Self.lists(url)
        case "marker": MarkerTimeline(rawValue: last).flatMap { timeline in Self.query("id", in: url).flatMap { $0.isEmpty ? nil : .marker(timeline, id: $0) } }
        case "settings": Self.settingsSet(url)
        case "tags": Self.tags(url)
        case "compose": Self.compose(url)
        case "tuning-set":
            // NaNや無限は、範囲に丸めても残り、整数に直すところで落ちるので受け付けない。
            Self.query("id", in: url).flatMap { id in
                Self.query("value", in: url).flatMap { value in
                    guard let number = Double(value) else { return .tuningChoice(id: id, rawValue: value) }
                    return number.isFinite ? .tuningSet(id: id, value: number) : nil
                }
            }
        case "browser":
            Self.query("url", in: url).flatMap(URL.init(string:)).flatMap { target in
                guard LinkBrowser.inApp.browser(for: target) == .inApp else { return nil }
                let style: LinkBrowser? = switch Self.query("style", in: url) {
                case "sheet": .inApp
                case "fullScreen": .inAppFullScreen
                default: nil
                }
                return .browser(target, style: style)
            }
        case "profile-edit": Self.profileEdit(url)
        default: nil
        }
        guard let parsed else { return nil }
        self = parsed
    }

    private static func query(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    /// URLにトークンが入る種類か。読めないURLでも、ログに書かないために使う。
    static func carriesSecrets(_ url: URL) -> Bool {
        url.scheme == scheme && url.host() == "add-account"
    }

    private static func addAccount(_ url: URL) -> DebugURL? {
        guard let instance = (try? InstanceAddress.parse(query("instance", in: url) ?? "")),
              let token = query("token", in: url), !token.isEmpty,
              let clientID = query("client_id", in: url), !clientID.isEmpty,
              let clientSecret = query("client_secret", in: url), !clientSecret.isEmpty
        else { return nil }
        return .addAccount(instance: instance, token: token, clientID: clientID, clientSecret: clientSecret)
    }

    private static func status(_ url: URL) -> DebugURL? {
        guard let statusCode = Int(url.lastPathComponent), (100..<600).contains(statusCode) else { return nil }
        let target: DebugFaults.Target
        if let name = query("target", in: url) {
            guard let named = DebugFaults.Target(rawValue: name) else { return nil }
            target = named
        } else {
            target = .api
        }
        return .status(statusCode, retryAfter: query("retry-after", in: url).flatMap { Int($0) }, target: target)
    }

    private static func settingsSet(_ url: URL) -> DebugURL? {
        guard let key = query("key", in: url) else { return nil }
        let value: SettingsSetValue
        if let json = query("value", in: url) {
            value = .json(json)
        } else if let file = query("file", in: url) {
            value = .file(file)
        } else {
            return nil
        }
        switch url.lastPathComponent {
        case "set": return .settingsSet(key: key, value: value)
        case "set-unavailable": return .settingsSetUnavailable(key: key, value: value)
        default: return nil
        }
    }

    private static func lists(_ url: URL) -> DebugURL? {
        switch url.lastPathComponent {
        case "create": query("title", in: url).flatMap { $0.isEmpty ? nil : .createList(title: $0) }
        case "delete": query("id", in: url).flatMap { $0.isEmpty ? nil : .deleteList(id: $0) }
        default: nil
        }
    }

    private static func tags(_ url: URL) -> DebugURL? {
        guard let name = query("name", in: url), !name.isEmpty else { return nil }
        switch url.lastPathComponent {
        case "follow": return .followTag(name: name)
        case "unfollow": return .unfollowTag(name: name)
        default: return nil
        }
    }

    private static func slowDownload(_ url: URL) -> DebugURL? {
        guard url.lastPathComponent == "slow" else { return nil }
        return .slowDownload(seconds: query("seconds", in: url).flatMap { Double($0) } ?? 10)
    }

    private static func slowMenuIcons(_ url: URL) -> DebugURL? {
        guard url.lastPathComponent == "slow" else { return nil }
        return .slowMenuIcons(seconds: query("seconds", in: url).flatMap { Double($0) } ?? 3)
    }

    private static func translation(_ url: URL) -> DebugURL? {
        switch url.path() {
        case "/fake": .fakeTranslation(delay: .milliseconds(query("delay", in: url).flatMap { Int($0) } ?? 70))
        case "/languages": .translationLanguages((query("set", in: url) ?? "").split(separator: ",").map(String.init))
        default: nil
        }
    }

    private static func slowLookups(_ url: URL) -> DebugURL? {
        guard url.lastPathComponent == "slow" else { return nil }
        return .slowLookups(seconds: query("seconds", in: url).flatMap { Double($0) } ?? 3)
    }

    private static func slowUploads(_ url: URL) -> DebugURL? {
        guard url.lastPathComponent == "slow" else { return nil }
        return .slowUploads(seconds: query("seconds", in: url).flatMap { Double($0) } ?? 5)
    }

    private static func crash(_ url: URL) -> DebugURL? {
        guard let kind = CrashKind(rawValue: query("kind", in: url) ?? "abort") else { return nil }
        switch url.lastPathComponent {
        case "next-row": return .crash(kind, onNextRow: true)
        case "now": return .crash(kind, onNextRow: false)
        default: return nil
        }
    }

    private static func notice(_ url: URL) -> DebugURL? {
        let seconds = query("seconds", in: url).flatMap { Double($0) }
        // 正の有限値だけを受け付ける。NaNや無限大はDurationにできず落ちるため。
        if let seconds, !(seconds.isFinite && seconds > 0) { return nil }
        let title = query("title", in: url)
        switch url.lastPathComponent {
        case "progress": return .progressNotice(seconds: seconds ?? 60, title: title)
        case "transient": return title.map { .transientNotice(title: $0, seconds: seconds) }
        default: return nil
        }
    }

    private static func mediaLimits(_ url: URL) -> DebugURL? {
        func value(_ name: String) -> Int? { query(name, in: url).flatMap { Int($0) } }
        return .mediaLimits(MediaLimits(
            imageSizeLimit: value("image-size"),
            imageMatrixLimit: value("image-matrix"),
            videoSizeLimit: value("video-size"),
            videoMatrixLimit: value("video-matrix"),
            videoFrameRateLimit: value("video-frame-rate")
        ))
    }

    private static func inject(_ url: URL) -> DebugURL? {
        guard let tab = Tab(rawValue: url.lastPathComponent), let file = query("file", in: url), !file.isEmpty else { return nil }
        return .inject(tab, file: file)
    }

    private static func compose(_ url: URL) -> DebugURL? {
        if url.lastPathComponent == "reply" {
            return query("file", in: url).map { .composeReply(file: $0) }
        }
        if url.lastPathComponent == "insert" {
            return .composeInsert(text: query("text", in: url) ?? "", inReplyToID: query("reply", in: url), quotedStatusID: query("quote", in: url))
        }
        let text = query("text", in: url)
        let pollOptions = query("poll", in: url).map { $0.components(separatedBy: ",") }
        guard let mediaCount = Int(query("media", in: url) ?? "0"), mediaCount >= 0, text != nil || mediaCount > 0 || pollOptions != nil else { return nil }
        return .compose(text: text, mediaCount: mediaCount, pollOptions: pollOptions)
    }

    private static func profileEdit(_ url: URL) -> DebugURL? {
        var crop: ProfileImage?
        if let name = query("crop", in: url) {
            guard let image = ProfileImage(rawValue: name) else { return nil }
            crop = image
        }
        return .profileEdit(note: query("note", in: url), field: query("field", in: url), crop: crop)
    }

    private static func autoScroll(_ url: URL) -> DebugURL? {
        let preload = query("preload", in: url).flatMap(Int.init)
        if let value = query("preload", in: url), Int(value).map({ $0 > 0 }) != true { return nil }
        if let rate = query("rate", in: url).flatMap(Double.init), rate.isFinite, rate > 0,
           let duration = query("duration", in: url).flatMap(Double.init), duration.isFinite, duration > 0, rate * duration < Double(Int.max) / 2 {
            return .autoScroll(.rows(perSecond: rate, duration: duration), preload: preload)
        }
        guard let distance = query("distance", in: url).flatMap(Double.init), distance.isFinite,
              let speed = Double(query("speed", in: url) ?? "2000"), speed.isFinite, speed > 0, speed < Double(Int.max)
        else { return nil }
        return .autoScroll(.points(distance: distance, speed: speed), preload: preload)
    }

    private static func emojiReaction(_ url: URL) -> DebugURL? {
        guard let name = query("name", in: url), !name.isEmpty, let count = Int(query("count", in: url) ?? ""), count >= 0 else { return nil }
        return .emojiReaction(statusID: query("id", in: url), name: name, count: count, me: query("me", in: url) == "1")
    }

    private static func viewer(_ url: URL) -> DebugURL? {
        guard let index = Int(query("index", in: url) ?? "0"), index >= 0 else { return nil }
        return .viewer(index: index)
    }
}
/// 自動スクロールの速さの決め方。
enum AutoScrollPace: Equatable {
    /// 決まった距離を、決まった速さ（pt/秒）で動かす。距離が負なら上へ。
    case points(distance: CGFloat, speed: CGFloat)
    /// 決まった秒数、1秒に決まった件数ずつ下へ動かす。
    case rows(perSecond: Double, duration: Double)
}
#endif
