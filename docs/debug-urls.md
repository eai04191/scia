# 検証のためのURL

`scia-debug://`のURLで、実物で出しにくい状態を作って確かめる。DEBUGのビルドだけに入る。URLは`Tools/sim.sh open '<使う端末>' '<URL>'`で送る。検証の機能を足したら、ここに足す。

## セッションとアカウント

- `Tools/sim.sh open '<使う端末>' 'scia-debug://dummy-session'`で、通信しないダミーの投稿と通知でホームと通知の画面に入れる。ログインしていない端末（機種ごとに作る一時的な端末など）でも、ログイン済みの端末でも入れる。ログイン画面のデバッグ用のボタン「ダミーのデータで入る」でも入れる。ログイン済みの端末ではアカウントのメニューにダミーのアカウントが並び、本物のアカウントを選ぶと戻る。Keychainには保存しないので、起動し直すと保存してあるアカウントかログイン画面に戻る。投稿への操作はサーバーに届かず失敗する。新しい端末では最初にURLを送ったときに「“Scia”で開きますか？」が出るので、一度「開く」をタップする必要がある
- `scia-debug://new-window`で、新しいウィンドウを開く。iPadとMacで、ウィンドウごとのアカウント（docs/account-screen.mdの「ウィンドウとアカウント」）を確かめるのに使う。送ったURLはいちばん手前のウィンドウが受ける
- 絵文字のリアクション（Fedibirdの拡張、docs/emoji-reaction.md）の実物は、`Scia 4`に保存してあるFedibirdのアカウントで確かめる。`Tools/sim.sh acquire 'Scia 4'`で端末を指定して借り、`Tools/sim.sh open 'Scia 4' 'scia-debug://account?acct=<ハンドル>'`で、メニューを触らずに保存してあるアカウントに切り替える。付け外しは、ほかの人に通知が届かないよう、そのアカウントの自分の投稿で試し、確かめたら外す。リアクションの通知は`Tools/inject/notification-emoji-reaction.json`を流して見る
- ほかのサーバーのカスタム絵文字は、ログインせずに絵文字ピッカーへ出せる。`Tools/sim.sh ctl '<使う端末>' spawn defaults write net.mizle.scia debug.customEmojiHost <ホスト名>`を入れて起動し直すと、今のアカウントの絵文字のリストの代わりに、そのサーバーの`api/v1/custom_emojis`を読む。端末に残したリストと画像を使わせないときは、アプリのLibrary/Cachesの`CustomEmojis`と`EmojiImages`を消してから起動する。読んだリストは今のアカウントのサーバーのリストとして端末に残るので、確かめ終えたら`Tools/sim.sh ctl '<使う端末>' spawn defaults delete net.mizle.scia debug.customEmojiHost`で外し（`Tools/sim.sh reset`では外れない）、アプリを終了してLibrary/Cachesの`CustomEmojis`と`EmojiImages`を消す

## 設定

- 確かめの準備で設定を変えるときは、設定の画面をタップでたどらずに、`scia-debug://settings/list`で項目を探し、`scia-debug://settings/set?key=<キー>&value=<パーセントエンコードしたJSONの値>`で入れる。`list`はキー、今の値（アプリの既定値を使っていれば`default`）、設定の画面での場所（「表示 > メディア > 高画質のサムネイル」）を、タブで区切って1行ずつ、アプリのDocuments/AgentDump/settings.txtに書き出す。`set`は画面で変えたときと同じく、開いているアカウントが読むプリセットに書き、開いている画面にもすぐ効く。1行目に`set <キー>: ok`か失敗の理由を出し、2行目から一覧を書き出す。値は真偽値、数、文字列、文字列の配列、nullで書く。アプリが読めない値（種類の違い、知らない選択肢、範囲の外の数、知らない並びの項目）は、読む側が既定値に戻して効かないので、書かずに失敗する。並びの値は一覧に出る形（`["item:home","more",...]`）で書く。タブの並び（`tabLayout`）は開いているアカウントのものを書く。並ぶのはプリセットに含める値と、タブと自動翻訳の画面のプリセットに含めない値
- 設定の画面をタップで変えるのは、設定の画面そのものを確かめるときだけにする

## 入力と新着の保留

- 投稿欄の本文はシミュレーターのツールの`text`やクリップボードで入らないことがある。`Tools/sim.sh open '<使う端末>' 'scia-debug://compose?text=<パーセントエンコードした本文>'`で、書き始めて本文を置き換える。打ったときと同じく、末尾の語の補完も出る。`scia-debug://compose/close`で、下書きを残してカプセルに戻す。`scia-debug://compose/open`で、下書きを変えずにカプセルを選択したときと同じく書き始める。`scia-debug://compose/reply?file=<ファイル名>`で、`inject`と同じ置き場所のファイルにある最初の投稿へ返信を始める。`&media=<枚数>`を付けるか`text`の代わりに渡すと、番号を描いた色違いの画像（1枚目から赤、青、オレンジ、紫）を添付に足す。ペーストと同じ経路でサーバーに送る。`&poll=<パーセントエンコードした選択肢を,で区切る>`を付けるか`text`の代わりに渡すと、投票の欄を出して選択肢を置き換え、フォーカスは本文に残す。選択肢は日本語のキーボードで打つと崩れるので、これで入れる。ピッカーはピッカーそのものを確かめるときだけ使う
- 自分のプロフィールの編集は`Tools/sim.sh open '<使う端末>' 'scia://profile-edit'`で開く。日本語のキーボードでは半角の`:`や`@`を打てないので、補完を確かめるときは、`scia-debug://profile-edit`に`?note=<パーセントエンコードした本文>`で自己紹介を、`?field=<パーセントエンコードした本文>`で足す補足情報の内容を、補完したい語（`@agent_testin`や`:chigau_0`など）にして開く。打ったときと同じく、末尾の語の補完が出る
- タイムラインの一番上にいると、新着で行が下へずれ、dumpで読んだ座標が古くなる。タイムラインの行をタップする前に`scia-debug://arrivals/hold`を送ると、ホームと通知のタブは新着を挿入せずに溜める。終わったら`scia-debug://arrivals/release`で、溜まった新着をまとめて挿入する。ストリーミングはつないだままなので、`streaming/offline`と違って、切断の表示やポーリングでタイムラインが動かない。再接続などで新着を読む補完も、解くまで見送る。投稿の編集や削除と、保留を送る前に始まっていた補完の結果は、すぐ反映される
- ハードウェアキーボードがつながった扱いだと、ソフトウェアキーボードが出ない。キーボードが出た状態を確かめるときは、`make sim-keyboard`で、借りている端末のハードウェアキーボードを外す。フォーカス済みの入力欄にも出るが、出るまで少しかかるので、直後のスクリーンショットで判断しない。`KEYBOARD=hardware`を付けると再接続する

## ダミーの投稿と通知

- ビューアの確認にはデバッグメニューのダミー投稿（形の違う4枚、縦長1枚、画面より小さい3枚、透過画像1枚、動画とGIF、音声付きの長い動画）を使う。通信せずにタイムラインの一番上に出せる（起動し直すと消える）。動画とGIFは初回だけ端末で書き出すため、少し遅れて流れる
- agentはメニューを開かず、起動済みのアプリへ`Tools/sim.sh open '<使う端末>' 'scia-debug://dummy/<種類>'`でダミー投稿を流す。種類は`arrivals`（新着10件）、`images`（4枚）、`tall`（縦長1枚）、`small`（画面より小さい3枚。3枚目は元の大きさを付けない）、`transparent`（透過画像1枚）、`hdr`（灰色の地に白の帯と、その真ん中に白の4倍の明るさの帯を描いた、HLGのHDRの画像1枚。設定の「HDRのメディアの明るさ」で帯の明るさが変わるかを、実機で確かめる。シミュレーターはHDRを描けない）、`video`（動画とGIF）、`long-video`（経過した秒数を描いた90秒の動画。音声トラックは付くが無音）、`link-card`と`link-card-image`（リンク先だけのカードで流し、5秒後に通信せずに画像のないカード、画像付きのカードを届ける。届いたときの動きを、動きの途中の操作と合わせて確かめる）、`link-card-sensitive`（`link-card-image`を閲覧注意の投稿で流す）、`x-post`（Xの投稿へのリンクだけのカードで流し、5秒後にfxtwitterに頼まずに、4枚の画像付きで、ほかのXの投稿を引用したXの投稿を届ける。カードは設定の「表示」の「リンク先の読み込み」で「Xの投稿を展開」がオンのときだけ出る）、`spoilers`（注意書きのある4件。4枚の画像、画像のないXの投稿、4枚の画像付きのXの投稿、画面より長い本文で、注意書きを開閉する動きを見比べる。Xの投稿は流す前に届けておく）、`filtered`（サーバーのフィルターに一致した6件を流す。警告、警告と注意書き、2つのフィルターの警告、添付ファイルのぼかし、2つのフィルターのぼかし、隠すの6つで、隠す1件はタイムラインに出ない）、`animated-emojis`（動くカスタム絵文字を8個ずつ入れた40件。絵文字はmisskey.ioの実物なので通信が要る）、`polls`（投票の付いた4件。複数選べない、複数選べる、締め切るまで票数を隠す、締め切った投票。投票と更新は通信せず、1秒待ってから票を足した結果を返す）、`quotes`（引用のある4件。引用元に画像と入れ子の引用、引用元に注意書き、承認待ち、ミュートしている人。引用元もサーバーにないので、カードを選択して開くスレッドは読み込めない）、`reactions`（絵文字のリアクションの付いた4件。1つ、折り返すほど多い、カスタム絵文字とほかのサーバーのカスタム絵文字、数の大きいもの。列はサーバーが絵文字のリアクションに対応しているときだけ出る。投稿はサーバーにないので、付け外しは失敗して戻る。ほかの人のリアクションの数の変化は、`scia-debug://emoji-reaction?name=<パーセントエンコードした絵文字>&count=<数>`で、選んでいるタブで一番上に見えている投稿に、ストリーミングと同じ経路で当てる。`me=1`で自分がしたもの、`count=0`でなくなる）。アプリが起動していないときに送ると、アプリは起動するがダミーは流れない
- 実データにない投稿や通知の見え方は、APIの応答と同じ形のJSONを、ログインした端末のままタイムラインに流して確かめる。`xcrun simctl get_app_container '<使う端末>' net.mizle.scia data`のDocuments/DebugInjectにファイルを置き、起動済みのアプリへ`Tools/sim.sh open '<使う端末>' 'scia-debug://inject/<home|local|federated|notifications|announcements>?file=<ファイル名>'`を送ると、ストリーミングの新着と同じ経路で流す。ホーム、ローカル、連合は`Status`の配列、通知は`Notification`の配列、サーバーのお知らせは`Announcement`の配列で書く。お知らせのシートは`scia://announcements`で開く。開くとサーバーから再読み込みして流したお知らせが消えるので、開いてから流す。雛形は`Tools/inject/`にあり、実サーバーの`api/v1/statuses/<id>`の応答をそのまま`status`に入れてもよい。IDはタイムラインの一番新しいものより大きくし、流すたびに変える（同じIDは流れない）。ホームの投稿のIDはMastodonと同じく今のミリ秒の時刻を16ビット左へずらして作る。大きすぎるIDにすると、補完がそれより新しい投稿しか読まなくなる。流した投稿や通知はサーバーの既読位置に使わず、通知は補完の基準にも使わない。起動し直すと消える。読めないJSONは流さず、errorのログに残す
- ステータスバーの通知は`scia-debug://dummy/notifications`で、通知のタイムラインに入れずに続けざまに流す。`scia-debug://ticker-loop/on`にすると、出る、出ている、消えるを1件ずつ繰り返し、`scia-debug://ticker-loop/off`で止める。デバッグメニューの「ステータスバーの通知」の「出し続ける」と同じ。動きは画面ではなく数値で確かめる。`Tools/sim.sh ctl '<使う端末>' spawn defaults write net.mizle.scia debug.statusBarTickerTrace -bool true`にすると、背景を広げたり縮めたりしている間の毎コマ、描画中の背景の枠と中身の位置と不透明度を、`statusBarTickerTrace`のdebugレベルのログに書く

## 障害と遅延

- クラッシュした投稿の隔離（docs/crash-quarantine.md）の確認には、`Tools/sim.sh open '<使う端末>' 'scia-debug://crash/next-row?kind=<abort|trap|exception>'`のあと、タブを移るなどで投稿の行を組み立てさせて落とし、`xcrun simctl launch`で起動し直す。`scia-debug://crash/now?kind=<種類>`は行と関係なくすぐ落ち、隔離されないことを確かめるのに使う。送る内容の画面の状態は`scia-debug://catalog/crash-report`で見る
- トークンが無効になったときの表示の確認には、`Tools/sim.sh open '<使う端末>' 'scia-debug://unauthorized'`で、以後のREST APIに401を返させる。資格情報は消えず、起動し直すと戻る
- 読めなかった投稿や通知の行の確認には、`Tools/sim.sh open '<使う端末>' 'scia-debug://unreadable'`で、以後のホームと通知の応答の3件に1件を読めない形に壊して再読み込みする。起動し直すと戻る
- サーバーやプロキシの障害の表示の確認には、`Tools/sim.sh open '<使う端末>' 'scia-debug://status/502'`のように、以後のREST APIにそのステータスのHTMLのエラーページを返させて再読み込みする。`?retry-after=<秒>`を付けると`Retry-After`ヘッダーも返し、429や503で自動の通信を止めて明けたら再読み込みするところを確かめられる。`&target=<経路>`を付けると、REST API（`api`、省略時）のほかの経路にも返させる。経路は`media-proxy`（サーバーが中継する画像）、`files`（そのほかの画像やファイル、リンク先のページ）、`x`（fxtwitter）、`streaming`（つなぐときの応答を断る。開いている接続も切る）、`all`。`scia-debug://status/ok`か起動し直すと戻る
- サーバーにない機能を止める確認には、`Tools/sim.sh open '<使う端末>' 'scia-debug://unsupported/markers'`のように、以後その機能のAPIに404を返させて再読み込みする。機能は`markers`、`preferences`、`instanceV2`、`multipleStatuses`、`multipleAccounts`、`groupedNotifications`（通知のv2。v1で読む）、`notificationFilter`（保留中の通知）。起動し直すと戻る
- ストリーミングにつながらないときの表示とポーリングの確認には、`Tools/sim.sh open '<使う端末>' 'scia-debug://streaming/offline'`で、RESTは通したままストリーミングの接続を切り、以後の接続を失敗させる。`scia-debug://streaming/online`で戻す
- サーバーがホームを作り直している最中の確認には、`Tools/sim.sh open '<使う端末>' 'scia-debug://regenerating/on'`で、以後のホームの応答を中身はそのままステータスだけ206にする。補完は`scia-debug://streaming/offline`と`online`で再接続して起こす。`scia-debug://regenerating/off`か起動し直すと戻る
- 送る前に縮める流れの確認には`Tools/sim.sh open '<使う端末>' 'scia-debug://media-limits?image-size=1000000&video-size=3000000'`のように、投稿欄が使うサーバーのメディアの上限を、指定した項目だけ差し替える。項目は`image-size`・`video-size`（バイト）、`image-matrix`・`video-matrix`（画素数）、`video-frame-rate`。下書きのない状態で投稿欄を開いたときから効くので、下書きがあるときは起動し直してから送る。`scia-debug://media-limits/server`か起動し直すと戻る
- チップの列の動き（画面遷移の途中、pull to refreshの途中、ビューアの開閉）の確認には、`Tools/sim.sh open '<使う端末>' 'scia-debug://notice/progress'`で、出たままの「処理中」のチップを、進み具合を少しずつ進めながら60秒出す。アプリ全体のものなので、どの画面にも出る。`?seconds=<秒>`で長さを、`?title=<パーセントエンコードした文言>`で文言を変える。`scia-debug://notice/transient?title=<パーセントエンコードした文言>`で、数秒で消えるチップを出す（`&seconds=<秒>`で消えるまでの長さを変える）。2行に折り返す長い文言の出入り、差し替え、スワイプしてしまう操作を確かめるのに使う
- ダウンロード中のアプリ内通知の確認には、`Tools/sim.sh open '<使う端末>' 'scia-debug://download/slow'`で、以後の共有や保存のためのダウンロードを、進み具合を少しずつ進めながら10秒遅らせる。端末の中のファイルのダミー投稿の動画でも使える。`?seconds=<秒>`で時間を変え、`scia-debug://download/normal`か起動し直すと戻る
- 投稿のメニューを開いている間にユーザーのアバターが届くところの確認には、`Tools/sim.sh open '<使う端末>' 'scia-debug://menu-icons/slow'`で、以後のメニューで、まだ読んでいないユーザーのアバターを3秒遅らせてから読む。一度読んだ画像は起動し直しても端末に残るため、遅らせないと開いた時点で読み終わっている。読み込み済みの人は遅れないので、起動し直してから開く。デバッグメニューの「障害を起こす」の「メニューのアバターを3秒遅らせる」でも切り替えられる。`?seconds=<秒>`で時間を変え、`scia-debug://menu-icons/normal`か起動し直すと戻る
- プロフィールを開くのを待つ間の確認（選択し直す、タブを移る、「取得中」のチップ）には、`Tools/sim.sh open '<使う端末>' 'scia-debug://lookup/slow'`で、以後のプロフィールを開く操作と、ユーザーのメニューのメンションとハンドルのコピーで、相手を探すのを3秒遅らせる。`?seconds=<秒>`で時間を変え、`scia-debug://lookup/normal`か起動し直すと戻る
- 投稿ボタンを選択してからメディアの準備を待つ間の確認（待つのをやめる、折りたたむ、待つ間の失敗）には、`Tools/sim.sh open '<使う端末>' 'scia-debug://upload/slow'`で、以後の投稿欄のメディアのアップロードを5秒遅らせる。`?seconds=<秒>`で時間を変え、`scia-debug://upload/normal`か起動し直すと戻る

## 機能ごとの確かめ

- 自動翻訳は、シミュレーターでは言語が`unsupported`になるので、`scia-debug://translation/fake`で本文を2回つないだダミーの訳文に替えて確かめる。`?delay=<ミリ秒>`で1段落にかける時間を変える（既定は70）。設定の「自動翻訳」にもダミーの言語が並ぶ。`scia-debug://translation/system`か起動し直すと戻る。訳す言語は`scia-debug://translation/languages?set=en,ko`で置き換える。流れの速いタブでは新着で投稿が流れるので、動きは`scia-debug://dummy-session`のホームに`language`が`en`の投稿を`inject`して撮る。置き換えの動きはチューニングパネルの「自動翻訳の置き換え」を開くか、`scia-debug://catalog/translation-transition`で、繰り返し見られる
- 設定のストレージの画面が測る置き場所の確認には、`scia-debug://storage-probe`で、画面と同じ内訳と、置き場所ごとにアプリから読めるか（読めないときのエラー）を、アプリのDocuments/AgentDump/storage.txtに書き出す。実機ではアプリ内のSafariのデータ（SystemData）をアプリから読めず、シミュレーターでは読めるので、実機の値は検証用の実機で`xcrun devicectl device process launch --payload-url`で送り、`xcrun devicectl device copy from`で取り出して読む。アプリ内のSafariのデータを溜めるには、`scia-debug://browser?url=<パーセントエンコードしたURL>`でアプリ内のSafariでhttpかhttpsのURLを開く（設定の開く場所が「アプリ内のSafari（全画面）」なら全画面、ほかはシートで開く。`&style=fullScreen`か`&style=sheet`を付けると、設定によらずその出し方で開く。指で設定を切り替えられない実機で使う）
- 「フォロー中のハッシュタグ」の確認には、`Tools/sim.sh open '<使う端末>' 'scia-debug://tags/follow?name=<名前>'`でハッシュタグをフォローし、「フォロー中のハッシュタグ」に出す。`scia-debug://tags/unfollow?name=<名前>`で外す。サーバーのフォローを書き換え、フォローしたハッシュタグの投稿はホームにも流れるので、確かめ終えたら外す。ハッシュタグのタブはフォローと関係なく、ハッシュタグのタイムラインの右上の「タブ」で足す
- リストのタブの確認には`Tools/sim.sh open '<使う端末>' 'scia-debug://lists/create?title=<パーセントエンコードした名前>'`でリストを作り、再読み込みして並びに無効で足す。`scia-debug://lists/delete?id=<ID>`で消す。どちらもサーバーのリストを書き換えるので、確かめ終えたら消す。並びに足すときは、`scia-debug://settings/set`で`tabLayout`に書く（「設定」）
- アイコンのピッカー（docs/symbol-picker.md）は、使う画面を通らずに`Tools/sim.sh open '<使う端末>' 'scia-debug://symbol-picker'`でシートで開く。選ぶとシートが閉じ、選んだアイコンの名前をinfoのログに`debug symbol picker: selected <名前>`と出す。状態ごとの描かれ方は`scia-debug://catalog/symbol-picker`で並べる
- プロフィール画面の確認には`Tools/sim.sh open '<使う端末>' 'scia://profile/<user@domain>'`でホームのタブにプロフィールを開く。アプリが起動していなくても開く。フォローとフォローの解除は@Bot_testing@stellaria.networkで確かめる

- 投稿の高さが変わる、新着が入る、アクションバーを開く、を、メニューを開いている間や最上部にいるときと組み合わせて確かめるには、`scia-debug://catalog/timeline-motion`（部品カタログの「タイムラインの動きの実験」）を開く。実物のタイムラインに番号付きの投稿を並べる。対象の投稿はタップで選び、下の操作盤で本文の途中に5行足す・減らす、リンクカードを付け外しする（どちらも、投稿が編集されたときと同じ入口から並びを渡す）、アクションバーを開閉する、新着を足す。「メニューを開いている扱いにする」は、メニューを出さずに`menuWillShow`と`menuDidHide`だけを呼ぶ。「対象の投稿を毎秒編集する」は、オンにしたときの対象の投稿の本文の途中の行を、毎秒足したり削ったりし続ける。スクロールしながら、投稿が画面のどこにあるときの動きも見られる。実物のメニューを開いている間に起こすときは、「3秒後に行う」をオンにしてから選択する。位置を保つ基準の投稿と、スワイプのボタンを閉じる途中に溜めている並びの数は、操作盤の下に出る。操作のたびに、呼び出しにかかった時間、最初のコマまでの時間、そのあと1秒の最長のコマと落ちたコマの数も出る。コマはメインスレッドで測るので、描画のプロセスで進む動きそのものの重さは出ない。「ベンチマーク」は対象の投稿で5行足すと減らすを5回ずつ繰り返し、呼び出しの時間の中央値と最大、最初のコマまでの時間、落ちたコマの数をまとめて出して、クリップボードにも入れる。走っている間に`Tools/sim.sh dump`で画面を読むと、その分コマが落ちる。モデルを通さないので、モデルが新着を挿入するのを待つ判断は通らない

## 実機

- 指で操作できない検証用の実機でスクロールの重さを測るときは、`xcrun devicectl device process launch --device <UDID> --payload-url 'scia-debug://autoscroll?distance=<pt>&speed=<pt/秒>' <bundle id>`で、選んでいるタブのタイムラインを一定の速さで動かす。distanceを負にすると上へ戻す。慣性のない一定の速さなので、指で流したときとは動きが違う。条件をそろえて比べるためのもの。動かしている間の落ちたフレームは、指のスクロールと同じ仕組みで数え、アプリのDocuments/DebugAutoscroll.logに1行ずつ書き足すので、`xcrun devicectl device copy from --domain-type appDataContainer --domain-identifier <bundle id> --source Documents/DebugAutoscroll.log`で取り出して読む。設定を変えて測り比べるときは、`--payload-url 'scia-debug://appearance?json=<パーセントエンコードしたJSON>'`で、「外観」の「投稿」の選ぶ項目のうちJSONに書いたものだけを上書きする（例は`{"showsActionBarCounts":false}`）
- 絵文字ピッカーのグループのボタンで移るときの重さは、ピッカーを開いた状態（`scia://compose/emoji`）で`scia-debug://emoji-palette/section?index=<n>`を送り、n番目（0から。負なら後ろから）のグループのボタンを選択したのと同じく移らせて測る。移る間の並べ直し（`layoutSubviews`）1回ごとの時間の中央値・最大・合計と、セルの組み立ての回数と合計の時間と、落ちたフレームと、そのフレームに使った処理（`FrameWork.measure`で囲んだもの）を、アプリのDocuments/DebugEmojiPalette.logに1行ずつ書き足す。`index=0`で先頭に戻してから`index=-1`で最後のグループへ移ると、いちばん遠くへ移る

## デバッグ版だけの画面

- `scia-debug://viewer?index=<n>`（選んでいるタブで一番上に見えている画像付きの投稿を、n番目の添付ファイルでビューアに開く。代替テキストの全文はビューアの「代替テキスト」から開く）、`scia-debug://profile-edit?crop=<avatar|header>`（ダミーの画像でアバターかヘッダー画像の切り抜きを開く）、`scia-debug://discomfort-report`（違和感レポート）、`scia-debug://tuning`（チューニング）、`scia-debug://tuning-set?id=<項目のID>&value=<数か選択肢のrawValue>`（数のチューニングの値を変えるか、選択肢のチューニングを選ぶ。指でパネルを触れない実機で測るときに使う。アプリが起動していないときに`devicectl device process launch --payload-url`で送ると、値が変わらないことがあったので、起動してから送る）、`scia-debug://catalog`（部品カタログ）、`scia-debug://benchmark/<id>`（ベンチマーク）

## デバッグメニューと違和感レポート

- デバッグメニューはデバッグ版では常に出す。Releaseでは設定の「情報」の「ビルド」の行を7回タップするとオンになり（同じ操作でオフに戻る）、チューニング、部品カタログ、ベンチマーク、違和感レポート、当たり判定の表示、HDRの余地の表示だけを出す。通信や既読位置を変える検証の項目と`scia-debug://`は、DEBUGのビルドだけに入れる
- 実機で測って結果を貼ってもらう計測は、デバッグメニューの「ベンチマーク」に足す。`App/Sources/Debug/Benchmark/`に1つのファイルで`Benchmark`を作り、`Benchmark.all`に1行足す。結果の先頭にはビルド、端末、画面の最大フレームレート、低電力モードが付き、画面の「コピー」でまとめてコピーされる
- 違和感レポートはデバッグメニューから開く。シェイクで開くのはデバッグ版だけ。ユーザーが残した違和感レポートは、アプリのDocuments/DiscomfortReportsにJSONで保存される。シミュレーターでは`xcrun simctl get_app_container '<使う端末>' net.mizle.scia data`で場所を調べられる
