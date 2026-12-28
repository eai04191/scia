# 別のUIからSciaCoreを使う

SciaCoreだけで、iOSのアプリ（`App/Sources`）とは別のUI（AppKitのMac版など）を作るときの入口。ほかの`docs/`はiOSの画面ごとの決まりで書いてあるので、何をSciaCoreのコンポーネントに任せ、何をUIで書くかをここから引く。ここに挙げたコンポーネントの決まりはUIで書き直さない。書き直すと、同じSciaCoreでも読み込みの間合いや既読の位置がUIによって変わる。

## 通信を始めるところで、目的を名乗る

- 通信は始めるところで目的（`RequestPurpose`）を名乗る。名乗らずに送ると、通信の入口が送らずに失敗させる（`UndeclaredRequestPurpose`）。SwiftUIの`.task`や裸の`Task`は名乗らないので、そこから読み込みを始めると、どれも失敗する。決まりは[network.md](network.md)の「通信の目的」にある
- 使う人の操作で始めるなら`Task(.action) { … }`、表示のために読むなら`Task(.display) { … }`、通信しない処理は`Task(.withoutRequests) { … }`と書く。セッションに所属するオブジェクトで始める処理は、`TaskScope.run(_:_:)`に目的を渡す
- SwiftUIの`.task`は、中を`RequestPurpose.$current.withValue(.action) { … }`で囲む。SciaCoreはSwiftUIをimportしないので、囲んだ`.task(.action) { … }`の入口はUIが持つ（iOSは`App/Sources/RequestPurposeTask.swift`）

## アプリで1つ作るもの

- `TuningStore`: Releaseでも値を読むので、どのUIも作る。パネルを持たないなら`TuningStore(defaults: nil)`で既定値を使う
- `AppSettings`: 設定。サムネイルの回線の条件や、リンクを開く先もここから読む。アプリで1つ作るのはアプリのプリセットを読む設定で、ウィンドウに開いたアカウントの設定は`forAccount(_:)`で作り、そのアカウントのセッション（`AccountSession`）に渡す。ウィンドウの中の部品はそのアカウントの設定を読む（[preset.md](preset.md)）
- `HTTPClient`: API以外の通信の入口。決まりは[network.md](network.md)
- `NetworkConditionsMonitor`: 回線状態の監視。サムネイルの条件（`thumbnailPolicy(settings:tuning:)`）と、電波が戻った回数（`recoveryCount`）を出す
- `ImageStores`: アバター、添付ファイル、カスタム絵文字の画像のストア（`avatars`、`media`、`emojis`）と、サーバーごとのカスタム絵文字のリスト（`customEmojis`）。置き場所、読み方、再読み込みの間隔まで組んである。UIは画像の型の作り方（`PlatformImageMaker`）だけを渡す。絵文字の画像のストアはアカウントごとに作らない
- カスタム絵文字の画像は`ImageStores`が`emojiImageFiles`（`EmojiImageFiles`）に、端末に残した`api/v1/custom_emojis`の応答に載っている画像（A）とそれ以外（B）を分けて置く。応答が変わったら（`CustomEmojiCaches.onListsChanged`）、`EmojiImageFiles.updateListed(_:)`で分け直し、`EmojiPrefetch`でプリフェッチする。絵文字ピッカーのサムネイルは`emojiThumbnails`（`EmojiThumbnails`）。決まりは[animated-custom-emoji.md](animated-custom-emoji.md)
- 絵文字の画像を、ほかの画面で描くより高く求めるとき（絵文字ピッカーのプレビューやマスなど）は、`EmojiImageStore`の`image(for:pixelHeight:retriesNow:requester:)`と`animation(for:pixelHeight:requester:)`に、`addListener`に渡した所有者を渡す。再読み込みし終えたことはその所有者にだけ知らせ、前の画像で描けているほかの画面を再描画させない。所有者を渡さずに求めた画面があれば、すべてに知らせる
- 設定のストレージの「絵文字」の中の行は、`EmojiStorageRow.rows(_:)`で数える
- `MediaDownloads(files:localImageDirectory:download:)`: 添付ファイルを共有や保存に渡すときの、ファイルの用意。`ImageStores.mediaFiles`、`SettingsStore.userDisplayImageDirectory`、`MediaDownloads.network(_:)`を渡して作る。作ると、前に中断したダウンロードのファイルを消すので、2つ作らない。`fileForSharing(for:onProgress:)`がキャッシュになければダウンロードし、渡してよいコピーを返す。まとめて共有（`BatchShare`）の`fetch`にも同じものを使う
- `CrashMark`と`PostQuarantine`、`PostCrashReport`: クラッシュした投稿の隔離と、開発者に送る文章（[crash-quarantine.md](crash-quarantine.md)）。行の処理の前にマークを付け、隠すのと送る画面はUIで書く
- `AccountRegistry`と`KeychainCredentialStore(service:)`: ログインしたアカウント。サービス名はUIで決める
- `SignedInAccounts`: ログインしているアカウントごとの「別のアカウントで」用のコンポーネント（`SignedInAccount`）の表。アプリに1つ持ち、ウィンドウごとに作らない。1つのアカウントに、`OtherAccount`、そのアカウントのクライアント、ハッシュタグの状態（`AccountHashtags`）、投稿欄の上限と既定値を持つ。使われたアカウントの分だけ作り、ログインし直しても同じものを使い続け、ログアウトしたら閉じて捨てる。ログインし直したら、サーバーから読んだものだけを、次に使うときに再読み込みする。ストリーミングはつながない
  - ほかのアカウントとして送るときは、`SignedInAccount.client`を使う（メモ、通報、「リストに追加」のシートでは、モデルが自分で選ぶ）。送るたびにまだログインしているかを確かめて今のトークンで送り、ログアウトしていれば何も送らずに`RemovedAccount`を投げる。`MastodonClient`はUIでは作れない
  - ウィンドウごとに持つのは絵文字のパレットのメニューとリアクションの絵文字ピッカーだけ（iOSは`App/Sources/OtherAccounts.swift`）。絵文字ピッカーは作ったときと`SignedInAccount.accessToken`が違えば、開くときに作り直す。出している間は作り直さない
- ログアウトは`AccountLogout.logOut(_:from:defaults:settings:images:)`。アカウントのリストから消し、そのアカウントのために保存した設定、メディアのキャッシュ、そのサーバーのカスタム絵文字のリストを消す。呼んだあと、そのアカウントのセッションを閉じ、残ったアカウントかログインの画面を出すのはUI。使う人がログアウトを選んだときだけ呼ぶ

## ログイン

- `LoginModel`と`OAuthClient`。`OAuthClient.Configuration`には戻る先のURLだけを渡す。アプリの名前と求めるスコープはSciaCoreが決める
- 認可の画面を出すのはUI（`LoginModel.startLogin(authenticate:)`に渡す）
- サーバーの応答を待つのが長引いたら`offersCancel`がtrueになるので、やめる操作を出して`cancelLogin()`を呼ぶ

## アカウント1つ分

- `AccountSession`を作り、閉じるまで持つ。アカウントを切り替えるときは、前のセッションを`close()`してから、次のアカウントのセッションを作る。アプリに1つの`SignedInAccounts`を渡し、同じアカウントを開いているほかのウィンドウと「別のアカウントで」につなぐ
- 画面を出すときに`start(networkRecoveryCount:)`を1度呼び、`NetworkConditionsMonitor.recoveryCount`を渡す。リトライの監視と、アニメーションの設定を始める。通信はしない
- そのあと`loadServerInfo()`を1度呼び、サーバーのバージョン、投稿欄の既定値、サーバーの機能を読む。起動してすぐのタイムラインの読み込みと同時に送ると、サーバーで順番待ちになってタイムラインが遅れるので、最初のタイムラインを読み終えてから呼ぶ（iOSでは`FeedTimelineModel.onInitialLoadFinished`）。`onPreferencesLoad`、`onCapabilitiesLoad`、`onCredentialsInvalid`は、呼ぶ前に置く
- アカウントごとに1つ持つコンポーネントは、セッションが作って持つ。UIでは作らない
  - `accounts`（`AccountCache`）: IDからアカウントを引く。セッションのクライアントとストリーミングが受け取ったアカウントを、読み始めた順で一番新しいものにして保持している。人のアバターや名前と、プロフィールを開くときに最初に出すアカウントは、ここから取る（[profile.md](profile.md)の「開いたときに出すアカウント」）
    - ハンドルしか持たない行き先（`AppDestination.profile(acct:)`など）は`AccountSession.account(handle:)`で、プロフィールのページのURLは`account(at:)`で探す。サーバーの検索は似た名前の人を返すことがあるので、書かれたハンドルの人だけを返し、違えば`ProfileNotFound`を投げる。サーバーのドメインを読めず、書かれた人か決められなければ、読めなかった理由を投げる
    - 2つのハンドルが同じ人を指すかは、`AccountSession.handles`（`HandleMatcher`）で比べる。`acct`にはログインしているサーバーの名前が付かず、ハンドルのサーバー名とつなぐ先のサーバー名が違うこともあるので、文字のままでは比べない。`SearchModel`にも渡す
    - 人のリストが誰のものかのハンドルは`ownerHandle(of:)`、まだ受け取っていない人なら`loadOwnerHandle(of:)`
  - `relationships`（`AccountRelationships`）: ほかの人との関係（フォロー、ミュート、ブロック、プロフィールでの紹介など）と、それを変える手順（[menus.md](menus.md)の「ユーザーのメニュー」）。ほかのアカウントの分は`OtherAccount.relationships`で、使い方は同じ
    - 変更は`ServerActions.change(_:of:as:)`で送る。確かめるか、済んだことと失敗をどう出すかも、そこで決まる（「メニューと確認と失敗」）。フォローのボタンのように、変わったことがその場で分かり、済んだことを知らせないものは`send(_:to:)`で直接送る。確かめてから送るものは先に`Confirmation.relationChange`を出し、失敗は`UserRelationChange.failureTitle`と理由で出す。結果が`alreadySending`なら、同じ変更を送っている途中なので何も出さない
    - メモの保存と「リストに追加」の中のフォローで変わった関係は、シートのモデルが入れるので、UIから伝えるものはない
    - 変わったことは開いているプロフィール（`ProfileModel`）と、ミュートとブロックの人のリスト（`AccountListModel`）に自分で反映される。ほかに関係を出すところ（人のリストの行に足すフォローのボタンなど）は、UIが`addListener(owner:showing:_:)`で受け取って再描画する。`showing`に渡すクロージャでは、呼ばれた時点で並べている全員のIDを返す。ドメインのブロックを変えると、そのドメインの人との関係をキャッシュから忘れ、ここで返した人の分だけを再読み込みして伝えるため
    - 関係を変えるボタンは`changesBeingSent(to:)`に途中の変更がある間、選択できなくする。フォローのボタンなら、`changesFollow`がtrueの変更だけを見る。ほかの画面で選択した変更も入り、送り始めたときと、失敗も含めて送り終えたときに`sendingChanged`が届く
    - ミュートかブロックをした人の投稿と通知は、`session.statuses`に登録した一覧から除かれる。期間を決めたミュートが明けたら、また並べる
    - 「ブロックしたドメイン」のリストは`DomainBlocksModel(session:)`、プロフィールの編集は`ProfileEditor(session:)`で作る。変えたことが`relationships`と`hashtags`に伝わり、保存したプロフィールは開いている自分のプロフィールに反映される
  - `notificationActions`（`NotificationActions`）: フォローリクエストの承認と却下（`answer(_:to:)`）と、通知の削除（`dismiss(_:)`）。済んだ通知は`session.statuses`に登録した通知の一覧から除かれ、変わった関係は`relationships`に伝わる。失敗の見出しは`FollowRequestDecision.failureTitle`と`SessionTexts.Failure.dismissNotification`
  - `hashtags`（`AccountHashtags`）: フォローしているハッシュタグ、プロフィールの注目のハッシュタグ、ハッシュタグのミュートと、それを変える手順（[menus.md](menus.md)の「ハッシュタグのメニュー」）。ほかのアカウントの分は`SignedInAccount.hashtags`
    - メニューは`menuActions(addToCompose:change:)`で作る。選択された変更を`send(_:to:)`で送り、済んだことと失敗をUIが出す。ミュートしたハッシュタグの投稿は、`session.statuses`に登録したタイムラインと通知から除かれる
    - 変わったことは「フォロー中のハッシュタグ」（`FollowedTagsModel`）と、開いている自分のプロフィール（`ProfileModel`）の注目のハッシュタグに自分で反映される
    - フィルターの画面でフィルターを変えたら`filtersDidChange()`を呼ぶ
    - 投稿欄の補完（`CompletionModel`）の取得元には、`CompletionModel.Sources.sharingFeaturedTags(with:)`で、書いているアカウントのものを渡す
  - `lists`（`AccountLists`）: 自分のリストと、作る、名前と設定を変える、消す手順（[lists.md](lists.md)、[tabs.md](tabs.md)の「リスト」）
    - 最初のタイムラインを読み終えてからと、アプリに戻ったときに`reload(purpose: .display)`を呼ぶ。読んだ結果も変えた結果も、タブの並び（`AppSettings.tabLayout(for:)`）に自分で反映されるので、UIはその並びを追って描く
    - リストを並べる画面には`content`を出す。まだ読めていないこと、読めなかったこと、リストがないことを分けてある。`failed`には`reload(purpose: .action)`を呼ぶボタンを添える
    - リストのタイムラインのメニューは、`list(_:)`で今の設定を見て組む。nilならまだ読めていないので、返信の表示と「ホームに表示しない」は出さない。返信の表示は`setRepliesPolicy(_:of:)`、「ホームに表示しない」は`setExclusive(_:of:)`、消すのは`Confirmation.deletingList(title:)`で確かめてから`delete(_:)`。どれも送れなければ`onFailure`に届く。作る`create(title:completion:)`と名前を変える`rename(_:to:completion:)`は、入れた名前を残して入力に戻せるよう、理由を`completion`に渡す
    - 開いているリストのタイムラインに反映することは`onEvent`で受ける。なくなったリストのタイムラインを止めて閉じるのと、アプリの中で変えた名前をタブと見出しに出すのがUIの分
  - `diagnostics`（`ConnectionDiagnostics`）: 接続の状態の画面に出す値。ストリーミングの状態とサーバーのバージョン（`diagnostics.serverVersion`）は、セッションが入れる
  - `xPosts`（`XPostStore`）、`polls`（`PollVoting`）、`translations`（`StatusTranslationStore`）: Xの投稿、投票、自動翻訳。設定の変化（Xの投稿の展開、自動翻訳の言語など）は、セッションがストアへ流す。自動翻訳は訳すコンポーネント（`StatusTranslationSetup`）をセッションに渡したUIだけが持つ。`hasTranslationLanguages`がfalseなら、UIは先読みする翻訳候補の組み立てを省ける
  - 届いたものを再描画するのはUI。`xPosts.onChange`、`translations?.onChange`、`onTranslationSettingsChange`で受ける。人との関係は`relationships.addListener(owner:showing:_:)`で受ける
- ストリーミングの接続の状態は`diagnostics.streaming`から読む（Observationで追える）。`streamingHub.onChange`は1つしか置けず、セッションが使うので、UIは置かない。タイムラインと通知（`FeedTimelineModel`、`NotificationsModel`）にはセッションが渡すので、オーバースクロールで見せる表示を`streamingStatus`につなぐだけでよい（[pull-status.md](pull-status.md)）
- 一覧のモデルは`init(…session:…)`で作る。作るとセッションに登録され、次のことを自分で行うので、UIは伝えなくてよい
  - 削除、編集、お気に入りなどで変わった投稿、ミュートかブロックをした人、ミュートしたハッシュタグを反映する
  - 最初か続きの読み込みに失敗したままなら、電波が戻ったときとレート制限が明けたときに読む。待っても直らない失敗も読むかは、一覧によって違う（[notices.md](notices.md)の「場面ごと」）
  - トークンが無効と分かったら、新しく読むのをやめる。`FeedTimelineModel`と`NotificationsModel`では、もう送っていた読み込みも止まる。ほかの一覧では続き、届いた分が並ぶ
- `session`を受け取らない一覧（`ThreadModel`と、UIが自分で投稿を並べる画面）は、`session.statuses.register(_:)`で登録すると、変わった投稿、ミュートかブロックをした人、ミュートしたハッシュタグを受け取る。`ThreadModel`は`session.register(_:)`でも登録すると、トークンが無効と分かったときに、末尾の読み込み中と失敗を「ログインし直す」に替える
- アカウントの設定（`onPreferencesLoad`）は、注意書きを最初から開くか（`ServerPreferences.expandsSpoilers`を`SpoilerExpansion`へ）に使う。アニメーションを再生するかとメディアの表示は、セッションが設定（`AppSettings`）へ保存する。添付ファイルをぼかすかは`MediaCovers`に`AppSettings.mediaDisplay`を渡して決める
- `tasks: TaskScope`を受け取るモデル（`ThreadModel`、`FiltersModel`、`NotificationPolicyModel`など）には、`session.tasks.child()`を渡す。`TaskScope`は手放すと閉じるので、画面を閉じたときに`close()`を呼ばなくてよい。モデルを所有するオブジェクトが解放されれば、読み込みもストリーミングの購読も止まる。設定の変更、ブロック、取り消しのような、使う人が選んだ変更の送信だけは止めず、送り終えるまでモデルが残る
- 編集履歴、APIの応答、クラッシュの報告のように、開いたときに1度読んで出す画面は`ContentLoader`に読む処理を渡して作る。開いたら`startIfNeeded()`、「再試行」を選択したら`retry()`を呼び、`state`のとおりに描く。画面と一緒に手放せば、読むのをやめる
- `backgroundTime`の引数と`enterBackground()`は、OSがバックグラウンドでアプリを止めるUIだけが使う。`FeedTimelineModel`、`NotificationsModel`、`ThreadModel`、`AnnouncementsModel`と、タブに置く`ProfileModel`の`enterForeground()`は、`enterBackground()`で止めた購読や読み込みを再開するので、`enterBackground()`を呼んだUIだけが呼ぶ
- `SavedStatusesModel`、`FollowedTagsModel`、`ScheduledStatusesModel`の`enterForeground()`は、開いたままアプリに戻ったときの再読み込み（[tabs.md](tabs.md)）なので、どのUIでもアプリに戻ったときに呼ぶ

## タイムライン

- 画面は`TimelineDisplay`に従う。モデルからの命令（位置を保つ行、上端に置く行、消える行を動かすか）を守るのがUIの役目。位置を保つ行を渡されなければ、見えている一番上の行の位置を保つ。`TimelineEntry.holdsReadingPosition`がfalseの行（検索の見出しなど）は、ほかに見えている行がないときだけ保つ（[search.md](search.md)の「確定したとき」）
- どの行を既読として報告し、どんな間は報告しないかは`ReadVisibility`。選んだ行のIDをそのまま`markRead(_:)`に渡す
- 末尾の何行手前で続きを読み、どのギャップをどちらの端から読むかは`TimelineLoadTrigger`。末尾に近いかは、行が新しく画面に出たときだけ判定して`approachEnd()`を呼ぶ。続きを読み終えた直後に呼び直すと、行を増やさない応答が続くサーバーへリクエストを送り続ける。近づいたギャップは`approachGap(_:from:)`に渡す。ギャップの行を選択したら、`gapDirection(for:in:)`で決めた向きを`selectGap(_:from:)`に渡す
- スクロールが止まったときと、まとめて行う操作のために行を選ぶのをやめたときは、`interactionDidSettle()`を呼ぶ。`TimelineDisplay.isUserInteracting`がtrueの間に溜めた新着は、ここで入る。行を選んでいる間は、スクロールが止まっても呼ばず、選ぶのをやめたときに呼ぶ（[batch-actions.md](batch-actions.md)の「選んでいる間」）。選ぶのをやめたときにドラッグか慣性でまだスクロールしていれば、止まってから呼ぶ。指を置いただけなら、離しても止まったことが分からないので、すぐ呼ぶ
- 本文を先に組み立てる行は`TimelineTextPrefetch.indices`。表示範囲と前回の表示範囲を渡すと、準備件数を増やさずに高速スクロールの移動先を優先する
- 引用元のカードは`session.statuses.quoteSources`を当てて出し、`onQuoteSourcesChange`で再描画する
- サムネイルにどの画像を読むかは`MediaThumbnailSelection`に、`NetworkConditionsMonitor.thumbnailPolicy(settings:tuning:)`の条件を渡して決める
- 添付ファイルのビューアで画像や動画を画面に収める大きさと置き場所は`MediaViewerFit`。避ける辺は中身の大きさと予約領域（`UIView.ReservedRegion`の`occlusion`）のフレームを`edges(for:avoiding:in:)`に渡して決める。収めた中身がかかる領域だけを避ける。拡大して画面より大きくなったら避けない

- 投稿、通知、人を並べる一覧のモデルは、どれも`TimelineModel`に従い、同じ形で始め、つなぎ、再読み込みする
  - `display`に画面を入れ、画面で起きたことを`TimelineModel`の関数へ伝える。どの一覧でも全部つないでよく、ギャップや既読位置のない一覧では何も起きない。画面とモデルをつなぐコードは1つでよい（iOSでは`TimelineViewController.connect(to:)`）
  - 画面を開くときに`startIfNeeded()`を呼ぶ。何度呼んでも、読み始めるのは1度だけ。起動してすぐ読む一覧では起動したときに呼ぶ
  - 読み始めたあとに画面をつないでも、別の画面に替えてもよい。つないだときに、今の並びと状態が届く
  - pull to refreshしたら`refresh()`を呼び、戻るまで更新コントロールを出し続ける。`ActionFailure`が返ったら、必ず出す。画面のほかの場所に出していない失敗で、出さないと、最新になったように見える。どの一覧でも同じ形で返る（予約投稿も同じ）。待っている間に、引いた画面が閉じられるか、ほかの画面の後ろになったら出さない（[notices.md](notices.md)の「場面ごと」）
  - 新着が届く経路の状態の表示（`streamingStatus`）を出す一覧は[pull-status.md](pull-status.md)に並べてある
- 中央と末尾に出す失敗（`TimelineContentState.failed`、`TimelineFooterState.failed`）に`loggedOutAccount`があれば、再試行のボタンの代わりに、そのアカウントにログインし直すボタンを置く。ボタンの名前は`TimelineScreenTexts.recovery(from:retry:)`、読み込めなかったギャップの行と検索の結果の行の文は`rowFailure(_:)`。トークンが無効と分かったら、セッションが登録した一覧を止め、この失敗を自分で画面に渡させるので、UIから止めたり、読み込み中の表示を替えたりしない（[notices.md](notices.md)の「場面ごと」）
- ブックマーク、お気に入り、引用した投稿（`SavedStatusesModel`）と、フォロー中のハッシュタグ（`FollowedTagsModel`）には、`TimelineModel`の関数のほかに、その一覧のあるタブを選んでいるかを`setTabSelected(_:)`で、アプリに戻ったことを`enterForeground()`で伝える。タブに置かずに開いたときは、開いた先のタブを選んでいるかを伝える。伝えないと、ほかの端末で変えた分が入らず、ブックマークなどでは外した行も残り続ける。`setVisible(_:)`とは違い、スレッドやビューアを上に重ねても、タブを選んでいる間はtrueのままにする
- 人のリスト（お気に入りした人、フォロワー、リストのメンバー、ミュート、ブロックなど）は、どれも`AccountListModel`を種類（`AccountListKind`）だけ替えて作る。見出しと、人がいないときの文は`TimelineTexts.accountList(_:)`、行のスワイプで解除する操作の名前とアイコンは`AccountListKind.removalTitle`と`removalChange`
  - ミュートとブロックの解除は`removalChange`と行の`Account`を`ServerActions.change(_:of:as:)`に渡して送る。確かめずに送る変更なので、相手との関係は読まなくてよい。行は、サーバーが受け付けたら除かれる
  - リストのメンバーは`changeMember(_:adds:)`で足したり外したりする。失敗は`onMemberFailure`で届くので、必ず出す
  - 足す人を探す画面のモデルは`ListMemberSearchModel(members:session:)`で、メンバーの画面のモデルから作る（[lists.md](lists.md)の「メンバー」）。`isLoaded`がtrueになるまでは開けないようにする。検索欄の下に`content`を出し、検索欄の文字は、変換の途中かと一緒に`update(_:isComposing:)`へ渡す。変換を確定して文字が変わらなくても、もう一度渡す
- 検索の画面は`SearchScreenModel(recents:session:)`で作る。検索欄の下の1つのリストに、打っている間は候補と最近の検索を、確定したら結果を並べる（[search.md](search.md)）。リストは`TimelineModel`の関数でつなぎ、検索欄で起きたことは`beginEditing(_:)`、`update(_:isComposing:)`、`submit(_:)`、`returnToResults()`で伝える
  - 結果を並べている間（`isShowingResults`）に使う人が検索欄の文字を変えたら、`update(_:isComposing:)`ではなく`beginEditing(_:)`を呼ぶ。消すボタンのように、フォーカスを入れずに変わったときも呼ぶ。呼ばないと、文字を消しても前の結果が残る
  - `onSubmit`で欄の語を替えてフォーカスを外し、`showsList`がfalseの間はリストを隠す。`onLeaveResults`で読んでいた行と画面の上での高さを記録し、`returnToResults()`で結果に戻したら、その行を同じ高さに置く。スクロール位置だけを記録すると、打ち直している間に上に入った結果の分だけ、読んでいた行がずれる
  - 投稿と人のほかの行（`TimelineEntry.search`）を選択したら`select(_:)`へ渡し、返ったものを開く。「すべて見る」のリストは`SearchModel(input:category:session:)`で作る
  - `onFound`で届いた投稿か人は、検索の画面がいちばん手前に見えているときだけ開く
- スレッド（`ThreadModel`）には、選択した投稿をそのまま渡す。ブーストならブーストされた投稿のスレッドになるので、中心の投稿は`focusID`で読む
- プロフィール（`ProfileModel`）は、投稿の並びを`TimelineModel`の関数でつなぎ、その上のヘッダーには`store`の値（名前、数、フォローのボタンなど）と、棚（`shelves`）とタブ（`showsTabs`）を出す。並びと棚を読み終えるのを待って一緒に出すのも、タブを替えても次が届くまで前の並びを残すのも、モデルが行う（[profile.md](profile.md)）
  - `store`と`isRelationshipSlow`はObservationで追って描く。`shelves`と`showsTabs`は、並びと同じコマで替えられるよう、`onHeaderChange`で描く。固定された投稿に出すフィルターの警告は、期限が切れると変わるので、棚が同じでも並びを渡すたびに呼ばれる。画面遷移に合わせて待たせるなら、`afterTransition`を入れる
  - ヘッダーがあるので、行がないときの読み込み中と失敗（`TimelineContentState`）は、画面の中央ではなくヘッダーの下に出す
  - タブは`select(_:)`、「投稿」の絞り込みは`setPostsFilter(_:)`、フォローのボタンは`toggleFollow()`、関係を読めなかったときの再試行は`reloadRelationship()`を呼ぶ。`toggleFollow()`は確かめずに送るので、`FollowState.toggleChange`に確認（`Confirmation.relationChange`）があれば先に出す。送れなければ`onFollowFailure`に届く
  - タブに置くプロフィールは`readsNewWhileShown: true`で作り、画面に出ているかを`setVisible(_:)`で伝える（[tabs.md](tabs.md)の「プロフィール」）。`enterBackground()`と`enterForeground()`も呼ぶのは、OSがバックグラウンドでアプリを止めるUIだけ
  - ほかの画面で変えたフォロー、固定、注目のハッシュタグ、紹介しているユーザーと、編集した自分のプロフィールは、自分で反映する
- 保留中の通知（`NotificationRequestsModel`）には、人数を持つ`NotificationPolicyModel`と、通知のタブの`NotificationsModel`を渡す。受け入れか無視が済んだあとの人数の再読み込みと、受け入れた通知の取り込みを待つのは、モデルが行う（[notification-filter.md](notification-filter.md)）。通知のタブに置くボタンのバッジと読み上げは`SessionTexts.pendingRequestsBadge(count:)`と`pendingRequests(count:)`
- `ScheduledStatusesModel`は、画面が`ScheduledStatusesDisplay`なのと、画面に出るたびに`appear()`、消えたときに`disappear()`を呼ぶところだけが違う。`appear()`で最新の予約を読む
- お知らせ（`AnnouncementsModel`）は、セッションを始めたときに`start()`を1度呼ぶ。シートが画面に出るたびに`appear()`を呼んでよいが、閉じたら必ず`disappear()`を呼ぶ。呼ばないと、次に開いたときに再読み込みせず、前の未読ドットも残る。行（`items`）、状態、未読の数はObservationで追える
- `ListMembershipModel`は、シートを開いたときに`load()`を呼ぶ

## 行に出す文言

- 行に出す文言はSciaCore（値の型の`title`や画面ごとの`…Texts`、String Catalog）から読む（`user_text_outside_core` lintで強制）。「キャンセル」「再試行」のような短い語も共通定数にせず画面ごとの`…Texts`に置く。「タップ」を含む文言はmacOSで動くと「クリック」になる

## 投稿

- 投稿欄は`ComposeModel`。`AccountSession.applyComposeDefaults(to:)`が済むまで`canPost`はfalseのまま。値だけが要るときは`composeDefaults()`で読む。書き始めたときに待たせないよう、セッションを始めたら`preloadComposeDefaults()`で先に読んでおく
  - 本文、注意書き、投票の選択肢の入力欄で文が変わったら、`inputDidChange(_:in:replacing:caret:by:startsUndo:)`に、変わったあとの文とカーソルの位置を渡し、取り消しかやり直しで変わったなら、そのどちらかも渡す。続けて打った文字のように、前の変更と一緒に1回の取り消しで戻る変更なら、`startsUndo`にfalseを渡す。選択した文が、打った文字（変換を始めた文字を含む）やペーストした文字などに置き換わったときは、変わる前に選択していた範囲も渡す。全部消すか全部置き換えたら引き継いだ公開範囲を忘れるため（[custom-visibility.md](custom-visibility.md)の「書きかけの投稿欄」）で、文が変わったことだけでは、置き換えたのか書き足したのかを見分けられない。変換中の文字が別の文字に変わったとき、取り消しかやり直しをしたとき、作文ツールで書き換えたときは、置き換えに数えないので、範囲を渡さない
  - `WritingAccountSwitcher`が返信先か引用元を探した結果を下書きに入れると、`text`の宛先も替わる。同じ処理の中で`onTargetResolved`が呼ばれるので、入力欄の文をそこで入れ替える。`text`をObservationで追って次の処理で入れ替えると、その前に打った文字と一緒に、入力欄に残っている前の宛先が`text`へ書き戻される
- 下書き（`ComposeModel`）は、アカウントの画面一式ではなくウィンドウが持つ。送った結果は送り始めたときの`ComposeAccount`の`onSubmitted`、`onScheduleRewritten`、`onRedraftDeleted`に渡る（[compose.md](compose.md)の「アカウントを変えるとき」）
- 書いているアカウントを替えるのは`WritingAccountSwitcher`。画面一式ごとに1つ作り、アカウントを替えて画面一式を作り直したら、前の画面一式を止めてから`rebind()`、「投稿するアカウント」で選択したら`choose(_:)`を呼ぶ。返信先と引用元を新しいサーバーで探すのも、入れた下書きの返信先と引用元を読み込むのも、書いているほかのアカウントからログアウトしたときに戻すのも、ここで行う。作らないと、返信先や引用元の付いた下書きを入れたあと、投稿できないままになる
  - 探している間は投稿させない。替えられなかったことと、返信先か引用元を外したことは`onFailure`で届くので、必ず知らせる
- 送れた結果（`onSubmitted`）は`session.statuses.reflect(_:usingTagsIn:)`に渡す。どの一覧へ配るかはそこで決まる
- 返信、引用、編集、再投稿、予約の再投稿、ほかのアカウントでのメンションを始めるときと、共有されたものやクラッシュの報告など、渡された下書きを入れるときは、どれも`ComposeStarter`を通す。書きかけの投稿欄で、進むか、確かめるか、断るかを決め、引用できるか分からない投稿と、編集や再投稿の元の本文を、始める前に読む。選択したアカウントからログアウトしていれば始めない。UIが書くのは、確認や断りの出し方（`ComposeStarter.Screen`）と、始めるときに`ComposeModel`を呼んで投稿欄を開くところだけ。確認を閉じたら、ボタンを選択せずに閉じられたときも、必ず1回答えを渡す。渡さないと、前に選択した操作の応答が届いても続きが始まらない。聞いている間に投稿欄が替わっていれば決め直すので、答えを渡した中で、次の確認か断りが呼ばれることがある
  - 応答を待つ間に別のものを始めたら、前に選択したものは始めず、断りも失敗も伝えない。待たずに始める返信なども通さないと、書いている返信が、あとから届いた応答で引用に替わる
  - 前に選択したものが読めないか断られたら、後から選択したものの確認を出している間でも、断りか失敗を伝える。確認が出たまま重ねて出せるようにする
  - 渡された下書きが入ったかを`insert(_:write:cancel:)`に返す。共有されたメディアのように、サーバーの設定を読み終えるまで添付できるかが決まらないものは`insertMedia(_:attach:cancel:)`で入れ、1つでも添付できたら`onAttached`を1回呼ぶ。呼ぶと、前に選択した操作のうち、まだ始まっていないものが止まる
  - 書いている下書きに文を足すだけの操作（今のアカウントのメンション、ハッシュタグ）は、通さずに`ComposeModel`へ足す
- 投稿欄の文言: 本文の上のラベル（返信先、引用元、編集、再投稿）は`ComposeModel.contextChip`、投稿ボタンの名前は`sendButtonTitle`、添付の状態は`ComposeAttachmentStatus.title`、絵文字のパレットの見出しは`EmojiPaletteSection.Kind.title`。添付を縮小した、ペーストした添付を足さなかった、ビューアでの添付の状態のチップは`Notice.mediaReduced(_:)`、`Notice.pastedMediaSkipped(_:)`、`Notice.draftStatus(_:progress:reduction:showFailure:)`
- メディアのサービスは`session.composeMediaService(makeThumbnail:)`、削除して再投稿するサービスは`session.composeRedraftService()`。UIは添付のサムネイルの作り方だけを渡す。ほかのアカウントで書くときは、`ComposeMediaService(client:settings:tuning:makeThumbnail:)`と`ComposeRedraftService(client:)`にそのアカウントのクライアントを渡す
- 投稿欄に渡すファイル（`LocalMediaFile`）は、`init(copying:in:mimeType:kind:)`でコピーして作る。`remove()`はファイルを置いたフォルダーごと消すので、使う人のファイルの場所を`init(url:mimeType:kind:)`にそのまま渡すと、そのファイルのあるフォルダーが消える
- リンクにタイトルを付けるときは、`PageTitleLoader`でページを読む。大きいページもog:titleを読み終えるか上限（`ResponseLimit.pageTitle`）まで読み進める。付けられなかった理由は`LinkTitleFailure`
- 投稿への操作（お気に入りや削除など）は、「メニューと確認と失敗」の`ServerActions`で送る。ある投稿を引用した投稿のタイムラインは、`SavedStatusesModel`を`.quotes(of:)`で作る（[quote.md](quote.md)）
- 選んだ投稿のまとめてブーストは`BatchReblog(session:interactions:)`、まとめて共有は`BatchShare(tasks:fetch:)`（[batch-actions.md](batch-actions.md)）。選んだタイムラインを離れても続けるので、画面ではなくセッションに1つずつ持つ。送る順、間隔、続けて始めた分の並べ方、失敗したところからの続きは中で決まる
  - UIが書くのは、進捗（`onProgressChange`）と、失敗と中止（`BatchReblog.onFailure`、`BatchShare.onFinish`）の出し方、止める前の確認、共有のシート。`BatchShare.onFinish`に`stopped`が届いたら、失敗にせず`Notice.shareStopped`を出す。失敗の「続きからブースト」は`canResume(_:)`がtrueのときだけ出し、選択されたら`resume(_:)`を呼ぶ
- 引用できるか、引用を取り消せるかは、サーバーで違うので、`session.capabilities.quotes`（`QuoteRules`）に聞く。投稿の`quoteApproval`を直接見ない。投稿のメニューには`StatusMenuContext.capabilities`で渡す（[quote.md](quote.md)の「Fedibirdの形」）
- 新しく投稿するときの既定（公開範囲、引用できる人、言語、閲覧注意）の画面は`PostingDefaultsModel`。保存は`AccountSession.updatePostingDefault(_:)`を通り、`onPreferencesLoad`で届くので、そこで`applyComposeDefaults(to:)`を呼んで投稿欄に反映する（[account-screen.md](account-screen.md)）

## メニューと確認と失敗

- ユーザーの表示の編集は共通の`UserMenuTree`が`editDisplay`命令を出し、`UserMenuActions.editDisplay`へ選んだ対象を渡す。UIは対象を解決し、既存の表示編集画面を開く。メニューの既定では非表示。
- 何を出すかはSciaCoreが決め、UIは描くだけにする。確認は`Confirmation`、メニューは`MenuNode`（`StatusMenuTree`など）
- 投稿とユーザーのメニューは、開くたびに、名前が`open`で始まる関数を1回呼んで組む。次に開いたときのための再読み込み（人との関係、ハッシュタグの状態、ほかのアカウントの分）も中で行うので、UIから別に呼ばない
  - 投稿のメニューは`StatusMenuTree.open(groups:includesFollowRequest:)`。並びは`AppSettings.statusMenuGroups(showsActionBar:)`で決める。アカウントと設定で決まる値は`StatusMenuContext`、メニューを出す行や画面で決まる値は`StatusMenuTree`のプロパティで渡す。メディアのメニューの「投稿」（`MediaMenuTree.statusMenu`）にも、これで組んだものを渡す
  - 保留中の通知の行のメニューは`StatusMenuTree.openNotificationRequest(from:context:)`
  - ユーザーのメニューは`UserMenuTree.open(groups:avatar:)`で、開いているプロフィールの「…」だけは`openOnProfileScreen(groups:)`。メンションや関係の項目の動きは`UserMenuActions(session:…)`で作る
  - 開かずに、投稿の項目を出せるかや今の名前だけを決めるとき（アクションバーのボタン、スワイプのボタン）は、何も送らない`StatusMenuTree.isAvailable(_:)`と`unopenedMenu(groups:)`を使う
- 受け持たない項目を外した並びは、`MenuLayout(defaultElements:)`で作る。使う人が設定で変えた並びから外すときは、`groups`から`excluding(_:)`で除く
  - 投稿のメニューの中の、ユーザーとハッシュタグのサブメニューと「別のアカウントで」から外すときは、`StatusMenuContext`を作ったあとに、`userMenu`、`hashtagMenu`、`otherAccountGroups`を`excluding(_:)`で除いた並びに替える。アプリ内のSafariを持たないUIは、`linkBrowser`を`.external`にする
- タップ、長押し、スワイプのボタン、アクションバーのボタンで選択された操作は、`ObjectActionResponse(to:from:primaryIsAvailable:actionBar:singleItemMenu:)`で、何をするかを決めてから行う。行えないときに何もしないか、チップを出すか、ふだんのメニューを出すかは、選択した場所で違う（[object-actions.md](object-actions.md)の「項目を行う」）
  - 長押しでは、返りが`objectMenu`なら長押しを受けずにふだんのメニューを出す。行のタップを受けるかは`ObjectActions.acceptsTap(primaryIsAvailable:)`で決める
  - 投稿の行で「アクションバーを開く」が開閉するかは`AppSettings.actionBarOpening(isThreadFocus:)`で決め、スワイプのボタンを出すかも同じ値で決める
- 失敗の文言は`ErrorPresentation`（`@_spi(FailureDisplay) import SciaCore`で読む）
- 選択しても応答が届くまで画面が変わらない操作は、待つのが長引いたら、待っていることを知らせる。引用、編集、再投稿を始めるのを待つ間は`ComposeStarter.onSlowChange`、削除は`ServerActions.slowDeletion`に渡した`SlowActivity`で受ける。後から選択したものだけを生かす操作は`LatestLookup`、ほかの操作は`SlowActivity.track(_:)`で待つ。待っていることを出すまでの長さは、どれも`TuningCatalog.profileLookupChipDelay`から読んで渡す
- メニュー、スワイプのボタン、アクションバーで選択した操作は、「別のアカウントで」の中の操作も含めて`ServerActions`に渡す。画面一式ごとに1つ作る。確かめてから送るか、済んだことをチップで伝えるか、失敗をチップとアラートのどちらで出すか、「最近の失敗」に残すかは操作とアカウントの組み合わせで違うので、UIで決めず、返された値のとおりに出す（[object-actions.md](object-actions.md)の「結果のチップ」と[other-accounts.md](other-accounts.md)の「共通」）
  - 投稿の操作は`step(for:on:as:)`、絵文字ピッカーで選択した絵文字は`addReaction(_:on:as:)`、行に出ているリアクションは`toggleReaction(_:on:)`、人との関係とハッシュタグの変更は`change(_:of:as:)`に渡す。誰として行うかは`ActingAccount`で渡し、「別のアカウントで」では`OtherAccountCommand.actingAccount`をそのまま使う
  - `ServerAction`の`confirmation`があれば出し、進むボタンが選択されたら`send(_:)`を呼ぶ。同じ操作の結果を待っていて送らなかったときは、渡したクロージャが呼ばれない。ボタンの途中の表示をここで戻す作りにすると、選択できないまま残る。`StatusActionStep.open`が返ったら、投稿欄か画面を開く。返信、引用、編集、再投稿は、同じ`ActingAccount`を`ComposeStarter`に渡して始める
  - 失敗（`ActionFailure`）は`style`のとおりに出す。`ComposeStarter`と`WritingAccountSwitcher`の失敗も同じ形で届くので、出す処理は1つでよい
  - `interactions`には`StatusInteractions(session:)`で作ったものを渡す。変わった投稿、関係、ハッシュタグは、開いている一覧とプロフィールに自分で反映されるので、UIから伝えるものはない
  - 操作を送る側から投稿欄の`ComposeModel`に届かない作りのUIは、`init(session:interactions:tasks:didDelete:)`で作り、`didDelete`の中で`ComposeModel.statusWasDeleted(_:accountID:willReset:)`を呼ぶ。呼ばないと、消した投稿の編集や再投稿が投稿欄に残る
- ミュートの期間の選択肢は`UserRelationChange.muteDurations`。`ServerActions`とシートのモデルが渡す結果には、どのアカウントで行ったかを付けてある。投稿欄からほかのアカウントとして送れたことは、UIが`OtherAccountTexts.title(_:handle:)`で先頭に付ける
- メニューをキャッシュした値でその場で組むためのキャッシュは`LatestValueCache`（自分のフィルターは`ServerFilterCache`）。読み込み中の行を出してから中身を差し替えずに済む
- ユーザーのメニューから開くメモ、通報、「リストに追加」のシートのモデルは、`ActingAccount`を渡して`session.noteEditor(for:as:)`、`session.reportDraft(accountID:acct:statusID:as:)`、`session.listMembership(accountID:acct:as:onFailure:)`で作る。送るクライアント、変わった関係を入れる相手、作ったリストをタブの並びに入れるか、文に付けるアカウントの名前は、この中で決まる。「別のアカウントで」を出すUIは、`AccountSession`に`SignedInAccounts`を渡しておく。渡さずに`.other`で作るとクラッシュする
  - メモの`save()`の結果は、`ServerAction`の結果と同じ出し方にする。`done`ならシートを閉じ、`failed`なら入力を残して閉じない。nilなら何も出さない
  - 通報の`submit()`は、送れたら数秒出すチップを返す。送れなければ`submitFailureLead`と`submitError`をシートの中に出す
  - 「リストに追加」の失敗は`onFailure`に`ActionFailure`で届く。フォローの確認は`followConfirmation`、リストを作れなかったときの見出しは`createFailureTitle`を使う
- ステータスバーに流す通知（[status-bar-ticker.md](status-bar-ticker.md)）の、どの1件をいつまで出すかは`StatusBarTickerModel`が決める。セッションに1つ作り、`NotificationsModel.onArrival`で届いた通知を`receive(_:verdict:)`へ渡し、`onChange`で届いた1件を描く。流せない間に届いたものは捨てるので、呼ぶ側で溜めたり、流せるかを先に確かめたりしない。OSのステータスバーを隠して描くUIは、戻し始めたら`isStatusBarReturning`をtrue、戻し終えたらfalseにする

## 設定

- 設定画面の構成・並び・名称はSciaCore（`SettingsPage`、`AppearancePage`、`NotificationAppearancePage`、`ObjectActionsScreen`、`SymbolPalette`等）から読み、UIは描画のみ行う。どの画面でも選んで決める項目を数値の項目より上に並べる
- フィルター（`FiltersModel`）、ブロックしたドメイン（`DomainBlocksModel`）、投稿のデフォルト（`PostingDefaultsModel`）、通知のフィルタリング（`NotificationPolicyModel`）のモデルは、前に読めた値があるときに再読み込みに失敗すると、値を残したまま`loadFailure`に理由を入れる。値がなければ、画面いっぱいに理由を出す。値があれば、出しているのが最新の値ではないかもしれないことを出せる（iOSでは出さない）
- 揃えて出すために応答を待つものは、`ResponseWait.limit`がたったら待つのをやめる（[vision.md](vision.md)の「想定外の応答への向き合い方」）

## SciaCoreにあるが、iOSの画面の作りに合わせた部品

`TextMorphPlan`（投稿欄のカプセルの1行から入力欄へ文字を動かす計画）、`MediaBarSwap`と`DragToDismiss`（ビューアの開閉）は、iOSの画面の重なりや動きに合わせてある。UIKitをimportしないので別のUIでもビルドできるが、同じ画面の作りでなければ使わない。

`SpringScroll`、`SpringDriver`、`FrameTicker`はこれに入らず、どのUIでも使える。`SpringDriver`と`FrameTicker`には、再描画ごとに経過時間を送る`FrameSource`を渡す（iOS版は`App/Sources/Timeline/DisplayLinkFrameSource.swift`の`DisplayLinkFrameSource`）。

## ユーザーごとの表示

- `AppSettings.userDisplays`は同じ`SettingsStore`を使う全セッションで共有する`UserDisplayStore`。`display(of:in:)`で`Account`または`LocalMention`から共有の`UserDisplay`を取得する。画面はその名前・絵文字・アバターを読む。`avatar(animates:)`は全体設定と個別設定を合成したURLと再生可否を返す。送信・コピー・共有には元のアカウントを使う。
- ログインしているアカウントの一覧は`SignedInAccountsModel.Row.display`、「操作の状況」の行の投稿者は`OperationStatus.Subject.authorName(in:)`が、変えた表示を返す。自分の`acct`にはサーバー名がなく、設定のアカウントのサーバー名を補って引くので、`SignedInAccountsModel`は行ごとにそのアカウントの設定で引く。`authorName(in:)`には今のアカウントの設定を渡す。
- `UserDisplayStore.save(_:for:in:imageData:)`と`remove(forKey:)`を編集・解除の入口にする。画像データはUIで切り抜いて渡す。永続化は`SettingsStore`へ委譲し、全ログインアカウントで共通、端末内保存、プリセット対象外。
- SwiftUIは`UserDisplay`の読み取りを購読する。UIKitで描画済みの文字や画像を持つ画面は`UserDisplayStore.observeChanges()`を既存の再描画の購読に含める。画面ごとに変更設定のキーや優先順位を判断しない。
- `AccountSession`は`ReceivedAccounts`の更新をセッションの`TaskScope`で購読し、既存の`AccountCache`で最新の情報を確認して表示モデルへ伝える。元情報は変更しない。表示モデルは直近の最大2,000人を保持し、画面が持ち続けているモデルは保持枠から外れても共有と更新を維持する。
- ほかのアカウントのクライアントが受け取った変化は、`SignedInAccounts`が同じように伝える。UIからつなぐものはない。`UserDisplayStore`は端末に1つなので、どのウィンドウから読む人も再描画される。
- ローカルユーザーのキーには接続先でなくWebFingerドメインを使う。`AccountSession.loadUserDisplayDomain()`で取得・保持する。セッションを使わないUIは`MastodonClient.accountDomain()`の結果をアカウントごとの`AppSettings.setUserDisplayDomain(_:)`へ渡す。未取得ならローカルユーザーの保存は失敗する。編集前は`prepareUserDisplay(_:)`を待つ。一覧のハンドルから開くときは`resolveUserDisplayAccount(acct:)`で一致する人だけを解決する。
- ハンドルしかない一覧では`UserDisplayLoader`で共有モデルを取得する。独自のアカウントキャッシュは持たず、未取得の元情報の通信と取消を画面の`TaskScope`で管理する。取得処理には`AccountSession.resolveUserDisplayAccount(acct:sharesRequests:)`へ`sharesRequests: false`を渡す。共有キャッシュの検索を待つと行の取り消しが検索へ伝わらないため、行の通信は共有しない。
- 選択画像は`SettingsStore.userDisplayImageDirectory`に置く。テストでは一時ディレクトリを渡す。アバターの読み込みは`ImageStores.avatars`を使う。
- `UserAvatarSymbol`は自分用アバターに選べるアイコンと表示名を持つ。画像の描画は各UIで行い、`UserDisplayStore.save`の`imageData`に渡す。

## スクロールの計測

- スクロールの累計hitchと操作時間は`ScrollHitchAccumulator`で集計し、表示文言は`ScrollHitchTexts`から読む。時刻はUI側の単調増加する時計から渡す。
