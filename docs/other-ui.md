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
- `CrashMark`と`PostQuarantine`、`PostCrashReport`: クラッシュした投稿の隔離と、開発者に送る文章（[crash-quarantine.md](crash-quarantine.md)）。行の処理の前にマークを付け、隠すのと送る画面はUIで書く
- `AccountRegistry`と`KeychainCredentialStore(service:)`: ログインしたアカウント。サービス名はUIで決める
- ログインしているアカウントごとの「別のアカウントで」用のコンポーネント（`OtherAccount`、そのアカウントのクライアント、ハッシュタグの状態、投稿欄の上限と既定値）は、アプリに1つ持ち、ウィンドウごとに作らない。使われたアカウントの分だけ作り、アカウントごとの`TaskScope`の子で始める。`AccountRegistry.accounts`を購読し、ログアウトしたアカウントと、ログインし直してトークンが変わったアカウントのコンポーネントは、その`TaskScope`を閉じて捨てる。ストリーミングはつながない。ウィンドウごとに持つのは絵文字のパレットのメニュー、リアクションの絵文字ピッカー、ハッシュタグ操作の完了・失敗チップの表示先だけ。ハッシュタグの操作は`StatusMenuTree.otherAccountHashtagActions`で、メニューを出すウィンドウが渡す（iOSは`App/Sources/SignedInAccounts.swift`と`OtherAccounts.swift`）
- ログアウトは`AccountLogout.logOut(_:from:defaults:settings:images:)`。アカウントのリストから消し、そのアカウントのために保存した設定、メディアのキャッシュ、そのサーバーのカスタム絵文字のリストを消す。呼んだあと、そのアカウントのセッションを閉じ、残ったアカウントかログインの画面を出すのはUI。使う人がログアウトを選んだときだけ呼ぶ

## ログイン

- `LoginModel`と`OAuthClient`。`OAuthClient.Configuration`には戻る先のURLだけを渡す。アプリの名前と求めるスコープはSciaCoreが決める
- 認可の画面を出すのはUI（`LoginModel.startLogin(authenticate:)`に渡す）
- サーバーの応答を待つのが長引いたら`offersCancel`がtrueになるので、やめる操作を出して`cancelLogin()`を呼ぶ

## アカウント1つ分

- `AccountSession`を作り、閉じるまで持つ。アカウントを切り替えるときは、前のセッションを`close()`してから、次のアカウントのセッションを作る
- 画面を出すときに`start(networkRecoveryCount:)`を1度呼び、`NetworkConditionsMonitor.recoveryCount`を渡す。リトライの監視と、アニメーションの設定を始める。通信はしない
- そのあと`loadServerInfo()`を1度呼び、サーバーのバージョン、投稿欄の既定値、サーバーの機能を読む。起動してすぐのタイムラインの読み込みと同時に送ると、サーバーで順番待ちになってタイムラインが遅れるので、最初のタイムラインを読み終えてから呼ぶ（iOSでは`FeedTimelineModel.onInitialLoadFinished`）。`onPreferencesLoad`、`onCapabilitiesLoad`、`onCredentialsInvalid`は、呼ぶ前に置く
- アカウントごとに1つ持つコンポーネントは、セッションが作って持つ。UIでは作らない
  - `accounts`（`AccountCache`）と`relationships`（`RelationshipCache`）: IDからアカウントと関係を引く。IDやハンドルしか持たない行き先（`AppDestination.profile(acct:)`など）は、ここから引く。`accounts`はセッションのクライアントとストリーミングが受け取ったアカウントを、読み始めた順で一番新しいものにして保持している。人のアバターや名前と、プロフィールを開くときに最初に出すアカウントは、ここから取る（[profile.md](profile.md)の「開いたときに出すアカウント」）
  - `diagnostics`（`ConnectionDiagnostics`）: 接続の状態の画面に出す値。ストリーミングの状態とサーバーのバージョン（`diagnostics.serverVersion`）は、セッションが入れる
  - `xPosts`（`XPostStore`）、`polls`（`PollVoting`）、`translations`（`StatusTranslationStore`）: Xの投稿、投票、自動翻訳。設定の変化（Xの投稿の展開、自動翻訳の言語など）は、セッションがストアへ流す。自動翻訳は訳すコンポーネント（`StatusTranslationSetup`）をセッションに渡したUIだけが持つ。`hasTranslationLanguages`がfalseなら、UIは先読みする翻訳候補の組み立てを省ける
  - 届いたものを再描画するのはUI。`xPosts.onChange`、`translations?.onChange`、`onTranslationSettingsChange`で受ける
- ストリーミングの状態の変化は、`streamingHub.onChange`ではなく`onStreamingChange`で受ける。`streamingHub.onChange`は1つしか置けず、セッションが使う
- 一覧のモデルは`init(…session:…)`で作る。`session`を受け取らない一覧（`ThreadModel`、`SearchModel`、`AccountNotificationsModel`、UIが持つ一覧）は、`session.statuses.register(_:)`で登録する。登録した一覧は削除、編集、お気に入りなどで変わった投稿を受け取る
- アカウントの設定（`onPreferencesLoad`）は、注意書きを最初から開くか（`ServerPreferences.expandsSpoilers`を`SpoilerExpansion`へ）に使う。アニメーションを再生するかとメディアの表示は、セッションが設定（`AppSettings`）へ保存する。添付ファイルをぼかすかは`MediaCovers`に`AppSettings.mediaDisplay`を渡して決める
- `tasks: TaskScope`を受け取るモデル（`ThreadModel`、`SearchModel`、`NotificationRequestsModel`、`AccountNotificationsModel`など）には、`session.tasks.child()`を渡す。`TaskScope`は手放すと閉じるので、画面を閉じたときに`close()`を呼ばなくてよい。モデルを所有するオブジェクトが解放されれば、始めた処理も止まる
- `backgroundTime`の引数と`enterBackground()`、`enterForeground()`は、OSがバックグラウンドでアプリを止めるUIだけが使う

## タイムライン

- 画面は`TimelineDisplay`に従う。モデルからの命令（位置を保つ行、上端に置く行、消える行を動かすか）を守るのがUIの役目
- どの行を既読として報告し、どんな間は報告しないかは`ReadVisibility`
- 末尾の何行手前で続きを読み、どのギャップをどちらの端から読むかは`TimelineLoadTrigger`。結果を`approachEnd()`と`approachGap(_:from:)`に渡す
- 本文を先に組み立てる行は`TimelineTextPrefetch.indices`。表示範囲と前回の表示範囲を渡すと、準備件数を増やさずに高速スクロールの移動先を優先する
- 引用元のカードは`session.statuses.quoteSources`を当てて出し、`onQuoteSourcesChange`で再描画する
- サムネイルにどの画像を読むかは`MediaThumbnailSelection`に、`NetworkConditionsMonitor.thumbnailPolicy(settings:tuning:)`の条件を渡して決める
- 添付ファイルのビューアで画像や動画を画面に収める大きさと置き場所は`MediaViewerFit`。避ける辺は中身の大きさと予約領域（`UIView.ReservedRegion`の`occlusion`）のフレームを`edges(for:avoiding:in:)`に渡して決める。収めた中身がかかる領域だけを避ける。拡大して画面より大きくなったら避けない

- 一覧のモデルの始め方はモデルごとに違う
  - `FeedTimelineModel`、`NotificationsModel`: 起動のときに読むなら`start(purpose:)`、開くまで読まないなら、画面に出るたびに`startIfNeeded()`。`startIfNeeded()`は何度呼んでもよい
  - `SavedStatusesModel`: 画面に出るたびに`startIfNeeded()`
  - `ScheduledStatusesModel`: 画面に出るたびに`appear()`、消えたときに`disappear()`
  - `ThreadModel`、`SearchModel`: 画面にプッシュする前に`start()`を1度
  - `NotificationRequestsModel`、`AccountNotificationsModel`: `start(purpose:)`を1度。再試行でも同じものを呼ぶ
  - `AnnouncementsModel`: セッションを始めたときに`start()`を1度、シートを開くたびに`appear()`
  - `ListMembershipModel`: シートを開いたときに`load()`

## 行に出す文言

- 行に出す文言はSciaCoreから読む。UIで書くと、同じ行がUIによって違う文言になる
  - 文言はSciaCoreのString Catalog（`Packages/SciaCore/Sources/SciaCore/Localizable.xcstrings`）から引く。「タップ」を含む文言はmacOSで動くと「クリック」になる
  - 投稿と通知の行: `PostTexts`（固定された投稿、「続きを読む」、注意書きとフィルターの警告、ぼかしの文言、投票のボタン、まとめた通知の「ほかN人」）、`ReplyLabel.title`、`QuoteDisplay.Reason.title`、`MediaCover.title(of:)`
  - 通知の文は`NotificationAppearance.phrase`、投票の票数と期限は`PollDisplay.summary`、一覧の空と終わりの文は`TimelineTexts`
  - 公開範囲の名前とアイコン: `VisibilityOption`の`title`と`symbolName`。サーバー独自の公開範囲は投稿の`limitedScope`と、ログインしているサーバーの`ServerCapabilities.customVisibilities.dialect`を渡して作る。投稿欄のボタンは`ComposeModel.visibilityOption`、選べる独自の公開範囲は`ComposeModel.customVisibilities`、サークルやリストの一覧は`ComposeModel.audienceDestinations(_:)`（docs/custom-visibility.md）
  - フォローのボタン: `FollowState.buttonTitle`。検索の種類と候補の行: `SearchCategory.title`、`SearchSuggestions.Action`の`title`と`symbolName`
  - 各画面: `NotificationPolicy.Item`と`Value`、`FilterResult.Context`と`Action`、`ReportCategory`、`StorageBreakdown.Category`、`ConnectionDiagnostics.StreamingState.title(of:)`の`title`など、値の型に文言がある
- 値の型に結び付かない画面の文言は、画面ごとの`…Texts`にある。iOSのアプリは使う人に見える文言をすべてここか値の型から読む（`make lint`の`user_text_outside_core`で止めている）ので、iOSの画面にある文言はどれもSciaCoreで見つかる
  - タイムライン: `TimelineScreenTexts`、`BatchActionTexts`（まとめてブースト）、`StreamingStatusTexts`（pull to refreshのときに見える接続の状態）、`ScheduledStatusTexts`、`SearchScreenTexts`、`AnnouncementTexts`、`EditHistoryTexts`、`MediaViewerTexts`
  - アカウント一式: `SessionTexts`（操作の失敗の見出しなど）、`HashtagChangeTexts`、`TabMenuTexts`、`NoticeTexts`、`OperationStatusTexts`、`StatusBarTickerTexts`、`LoginTexts`、`AccountSwitchTexts`、`CrashReportTexts`、`APIResponseTexts`、`InAppBrowserSheetTexts`
  - プロフィールとリスト: `ProfileTexts`、`AccountNoteTexts`、`ProfileEditTexts`、`ReportTexts`、`ListTexts`、`ModerationTexts`（ミュートとブロックのリスト）
  - 投稿欄: `ComposeTexts`。設定: `SettingsTexts`
  - 「キャンセル」「再試行」のような短い語も、画面ごとの`…Texts`に別々に置いてある。共通の定数はない

## 投稿

- 投稿欄は`ComposeModel`。`AccountSession.applyComposeDefaults(to:)`が済むまで`canPost`はfalseのまま。値だけが要るときは`composeDefaults()`で読む。書き始めたときに待たせないよう、セッションを始めたら`preloadComposeDefaults()`で先に読んでおく
- 下書き（`ComposeModel`）は、アカウントの画面一式ではなくウィンドウが持つ。アカウントを替えて画面一式を作り直したら、新しい画面一式の`ComposeAccount`を`rebind(home:writing:)`に渡し、返った`Rebinding`に従って返信先を探し直す。ログアウトで外した返信先は`pendingRetarget`に残り、探し終えたら`resolvePendingRetarget(_:)`を呼ぶまで投稿させない。送った結果は送り始めたときの`ComposeAccount`の`onSubmitted`、`onScheduleRewritten`、`onRedraftDeleted`に渡る（[compose.md](compose.md)の「アカウントを変えるとき」）。書いているアカウント（`writingAccountID`）からログアウトしたときも同じ`rebind`を呼ぶ
- 送れた結果（`onSubmitted`）は`session.statuses.reflect(_:usingTagsIn:)`に渡す。どの一覧へ配るかはそこで決まる
- 書きかけの投稿欄で返信、引用、編集、再投稿を始める前に、進むか、確かめるか、断るかは`Confirmation.starting(_:draft:now:)`が決める（共有されたものやクラッシュの報告など、渡された下書きを入れるときは`Confirmation.inserting`）。後から選んだ投稿の読み込みだけを使うのは`LatestLookup`
- 投稿欄の文言: 本文の上のラベル（返信先、引用元、編集、再投稿）は`ComposeModel.contextChip`、投稿ボタンの名前は`sendButtonTitle`、添付の状態は`ComposeAttachmentStatus.title`、絵文字のパレットの見出しは`EmojiPaletteSection.Kind.title`。添付を縮小した、ペーストした添付を足さなかった、ビューアでの添付の状態のチップは`Notice.mediaReduced(_:)`、`Notice.pastedMediaSkipped(_:)`、`Notice.draftStatus(_:progress:reduction:showFailure:)`
- メディアのサービスは`session.composeMediaService(makeThumbnail:)`、削除して再投稿するサービスは`session.composeRedraftService()`。UIは添付のサムネイルの作り方だけを渡す。ほかのアカウントで書くときは、`ComposeMediaService(client:settings:tuning:makeThumbnail:)`と`ComposeRedraftService(client:)`にそのアカウントのクライアントを渡す
- 投稿欄に渡すファイル（`LocalMediaFile`）は、`init(copying:in:mimeType:kind:)`でコピーして作る。`remove()`はファイルを置いたフォルダーごと消すので、使う人のファイルの場所を`init(url:mimeType:kind:)`にそのまま渡すと、そのファイルのあるフォルダーが消える
- リンクにタイトルを付けるときは、`PageTitleLoader`でページを読む。大きいページもog:titleを読み終えるか上限（`ResponseLimit.pageTitle`）まで読み進める。付けられなかった理由は`LinkTitleFailure`
- 削除は`Confirmation.deleting`で確かめてから`StatusDeletion.delete(_:onFailure:)`。どの一覧からも除き、投稿欄の編集や再投稿もやめる。ほかのアカウントの投稿を消したら、`ComposeModel.statusWasDeleted(_:accountID:willReset:)`をそのアカウントのIDで呼ぶ
  - `StatusDeletion`は、`init(session:composer:tasks:willResetComposer:)`で`ComposeModel`を渡して作る。削除を送る側から`ComposeModel`に届かない作りのUIは、`init(session:tasks:didDelete:)`で作り、`didDelete`の中で投稿欄へ伝える。同じ手順をUIで書き直さない
- 自分の投稿を引用できる人の変更は`QuoteControl.setPolicy(_:of:onFinish:)`、自分の投稿への引用の取り消しは、`Confirmation.revokingQuote(by:)`で確かめてから`QuoteControl.revoke(_:onFinish:)`。どちらも結果をどの一覧にも当てる。ある投稿を引用した投稿のタイムラインは、`SavedStatusesModel`を`.quotes(of:)`で作る（[quote.md](quote.md)）
- 引用できるか、引用を取り消せるかは、サーバーで違うので、`session.capabilities.quotes`（`QuoteRules`）に聞く。投稿の`quoteApproval`を直接見ない。投稿のメニュー（`StatusMenuTree`）には`capabilities`を渡す（[quote.md](quote.md)の「Fedibirdの形」）
- 新しく投稿するときの既定（公開範囲、引用できる人、言語、閲覧注意）の画面は`PostingDefaultsModel`。保存は`AccountSession.updatePostingDefault(_:)`を通り、`onPreferencesLoad`で届くので、そこで`applyComposeDefaults(to:)`を呼んで投稿欄に反映する（[account-screen.md](account-screen.md)）

## メニューと確認と失敗

- ユーザーの表示の編集は共通の`UserMenuTree`が`editDisplay`命令を出し、`UserMenuActions.editDisplay`へ選んだ対象を渡す。UIは対象を解決し、既存の表示編集画面を開く。メニューの既定では非表示。
- 何を出すかはSciaCoreが決め、UIは描くだけにする。確認は`Confirmation`、メニューは`MenuNode`（`StatusMenuTree`など）。投稿のボタンの操作可否だけが要る場合は`StatusMenuTree.isAvailable(_:)`で、メニューを開くときの更新情報を組まずに判定する
- 受け持たない項目を外した並びは、`MenuLayout(defaultElements:)`で作る
- 失敗の文言は`ErrorPresentation`（`@_spi(FailureDisplay) import SciaCore`で読む）
- 選択しても応答が届くまで画面が変わらない操作は、`SlowActivity.track(_:)`で囲み、`isSlow`の間は待っていることを知らせる。削除は`StatusDeletion.slowActivity`に渡す。待っていることを出すまでの長さ（`SlowActivity`と`LatestLookup(slowAfter:)`に渡す）は、`TuningCatalog.profileLookupChipDelay`から読む
- 付け外しの操作（お気に入り、ブースト、ブックマーク、会話のミュート、固定、リアクション）の失敗の見出しと、済んだことのチップの文言は、`StatusInteractions.Action`の`failureTitle(addsOnly:)`と`doneTitle(wasOn:)`。どの操作で済んだことを知らせるかは[object-actions.md](object-actions.md)の「結果のチップ」にある。ほかのアカウントで行ったときは、`OtherAccountTexts.title(_:handle:)`でどのアカウントで行ったかを先頭に付ける。相手との関係の変更は`UserRelationChange`の`doneTitle(_:)`と`failureTitle`、ミュートの期間の選択肢は`UserRelationChange.muteDurations`
- メニューをキャッシュした値でその場で組むためのキャッシュは`LatestValueCache`（自分のフィルターは`ServerFilterCache`）。読み込み中の行を出してから中身を差し替えずに済む
- 「リストに追加」の通信の入口は`session.listMembershipAPI(accountID:acct:)`

## 設定

- 設定の画面に何を、どの順で、どんな名前で並べるかは、SciaCoreから読む。UIはセクションと行を上から描き、行の部品（スイッチ、選択、値の行）を選ぶ
  - トップの画面は`SettingsPage.rootSections(handle:)`、各画面のタイトルは`SettingsPage.title`、親の画面の行に出す名前は`rowTitle`
  - 並びが決まっている画面（表示、操作、作成、メディア、リンク先の読み込み、情報）は`SettingsPage.sections`。行はほかの画面へ入る行（`.page`）か、その場で値を変える行（`.item`、`SettingsItem`）。UIが出せない行は除く
  - 対象の操作の画面（投稿、ユーザーなど）は`ObjectActionsScreen`。対象の名前と設定の場所は`ObjectEntity`
  - 選択肢の名前は値の型の`title`（`AccentColorChoice`、`InsertionMotion`、`LinkBrowser`、`ReblogVisibility`、`ComposeBarIdle`、`MediaDynamicRange`、`ImageUploadSize`、`VideoUploadSize`）
  - ストレージの画面は、内訳が`StorageBreakdown`、消すボタンが`StorageRemoveTarget`
- 「外観」の「投稿」と「外観」の「通知」の画面は、レイアウトの部品ごとの画面と、部品に結び付かないグループの画面に分ける（`AppearancePage`と`NotificationAppearancePage`）。画面に並べるテキスト、数値の項目、選んで決める項目は、その型の`texts`、`values`、`choices`。数値の項目の定義は`AppearanceCatalog`と`NotificationAppearanceCatalog`、選んで決める項目の定義は`AppearanceChoice`（名前、部品、選べなくする条件、見本で示す場所）。どの画面でも、選んで決める項目を数値の項目より上に並べる。`AppearancePage`の`sections`は、種類によらず1つのセクションにまとめる項目で、`otherChoices`のセクションの下に、読んだ順に並べる（`otherChoices`と`mainValues`には含まない）
- 外観の設定のトップの画面の部品の行は`PartLayoutTree.partSwitches`。スイッチをオンにするのは`PartLayoutTree.showing(_:)`、オフにするのは`setting(isHidden:of:)`。レイアウトの画面の行に名前の下に出す状態は`PostLayoutEditorTexts.status(isHidden:visibility:)`
- 外観の設定のアイテムの画面で、外観とレイアウトのどちらを開いて始めるかは`LayoutItemOrigin.initialPane`、開閉を付けるかと、外観プレビューとレイアウトプレビューのどちらを出すかは`LayoutItemPanes`、グループの名前は`LayoutItemPane.title`。4辺の余白をボックスの図で決める項目は、画面の型の`paddingBoxes`。レイアウトの画面のURLでの名前は`LayoutEditorScreen.layoutURLName`
- プレビューに並べる見本は`AppearancePreviewSamples`と`NotificationAppearancePreviewSamples`。「全体」の画面で並べる行の選択肢と、開いたときに選ぶ行は`GlobalAppearancePreviewRows`。UIは見本に使う画像を用意して場所を渡し（`PreviewSampleSources`）、`ImageStores`の`localData`で通信せずに返す
- iOSのアプリの外観の設定で親のプリセットに従わせる操作は、トップの画面の「すべて“親のプリセットの名前”に従う」（`AppearanceCatalog.resetAllTitle(parentName:)`）、トップの画面とレイアウトの画面の部品とグループの行と「レイアウト」の行の長押しのメニューと、項目の行ごとの「“親のプリセットの名前”に従う」（`SettingsTexts.Appearance.followParent(name:)`）の3つ
- 揃えて出すために応答を待つものは、`ResponseWait.limit`がたったら待つのをやめる（[vision.md](vision.md)の「想定外の応答への向き合い方」）
- お気に入りのアイコンは「全体」の`GlobalAppearance.favouriteIcon`で読み、登録前は`outline`、登録済みは`fill`で描く。ピッカーの候補は端末で使えるアイコンを`SymbolPalette.pairedOutlines(in:)`に渡して求める。
- アイコンのピッカー（[symbol-picker.md](symbol-picker.md)）に並べるものは`SymbolPalette.content(query:symbols:categories:recentNames:recentLimit:)`が、検索語の有無で、グループごとの並びか検索の結果を返す。データは`SymbolCatalog`、端末で使えて描けるアイコンへの絞り込みは`SymbolPalette.available(_:on:isDrawable:)`（描けるかの確かめ方だけをUIが渡す）、最近使ったアイコンは`RecentSymbols`、文言は`SymbolPaletteTexts`と`SymbolPaletteSection.Kind.title`

## SciaCoreにあるが、iOSの画面の作りに合わせた部品

`MediaBarSwap`、`TextMorphPlan`、`DragToDismiss`、`SpringDriver`、`FrameTicker`、`SpringScroll`は、iOSの画面の重なりや動きに合わせてある。UIKitをimportしないので別のUIでもビルドできるが、同じ画面の作りでなければ使わない。

## ユーザーごとの表示

- `AppSettings.userDisplays`は同じ`SettingsStore`を使う全セッションで共有する`UserDisplayStore`。`display(of:in:)`で`Account`または`LocalMention`から共有の`UserDisplay`を取得する。画面はその名前・絵文字・アバターを読む。`avatar(animates:)`は全体設定と個別設定を合成したURLと再生可否を返す。送信・コピー・共有には元のアカウントを使う。
- `UserDisplayStore.save(_:for:in:imageData:)`と`remove(forKey:)`を編集・解除の入口にする。画像データはUIで切り抜いて渡す。永続化は`SettingsStore`へ委譲し、全ログインアカウントで共通、端末内保存、プリセット対象外。
- SwiftUIは`UserDisplay`の読み取りを購読する。UIKitで描画済みの文字や画像を持つ画面は`UserDisplayStore.observeChanges()`を既存の再描画の購読に含める。画面ごとに変更設定のキーや優先順位を判断しない。
- `AccountSession`は`ReceivedAccounts`の更新をセッションの`TaskScope`で購読し、既存の`AccountCache`で最新の情報を確認して表示モデルへ伝える。元情報は変更しない。表示モデルは直近の最大2,000人を保持し、画面が持ち続けているモデルは保持枠から外れても共有と更新を維持する。
- セッション以外で作るクライアントも、同じ取得元の`ReceivedAccounts`・`AccountCache`・`AppSettings`を`UserDisplayStore.connect(accounts:settings:received:tasks:)`へ渡す。取得元の`TaskScope`は呼び出し側で保持し、終了時に閉じる。`ReceivedAccounts`の変化を読めるのは1か所だけなので、1つの取得元をつなぐのは1回にする。2回つなぐと、前のつなぎに変化が届かなくなる。`UserDisplayStore`は端末に1つなので、どのウィンドウから読む人も、つないだ1か所の変化で再描画される。ウィンドウに開いたアカウントのセッションとは取得元を分ける。
- ローカルユーザーのキーには接続先でなくWebFingerドメインを使う。`AccountSession.loadUserDisplayDomain()`で取得・保持する。セッションを使わないUIは`MastodonClient.accountDomain()`の結果をアカウントごとの`AppSettings.setUserDisplayDomain(_:)`へ渡す。未取得ならローカルユーザーの保存は失敗する。編集前は`prepareUserDisplay(_:)`を待つ。一覧のハンドルから開くときは`resolveUserDisplayAccount(acct:)`で一致する人だけを解決する。
- ハンドルしかない一覧では`UserDisplayLoader`で共有モデルを取得する。独自のアカウントキャッシュは持たず、未取得の元情報の通信と取消を画面の`TaskScope`で管理する。取得処理には`AccountSession.resolveUserDisplayAccount(acct:sharesRequests:)`へ`sharesRequests: false`を渡す。共有キャッシュの検索を待つと行の取り消しが検索へ伝わらないため、行の通信は共有しない。
- 選択画像は`SettingsStore.userDisplayImageDirectory`に置く。テストでは一時ディレクトリを渡す。アバターの読み込みは`ImageStores.avatars`を使う。
- `UserAvatarSymbol`は自分用アバターに選べるアイコンと表示名を持つ。画像の描画は各UIで行い、`UserDisplayStore.save`の`imageData`に渡す。

## スクロールの計測

- スクロールの累計hitchと操作時間は`ScrollHitchAccumulator`で集計し、表示文言は`ScrollHitchTexts`から読む。時刻はUI側の単調増加する時計から渡す。
