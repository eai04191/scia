# サーバー独自の公開範囲

Mastodonの4つ（公開、ひかえめな公開、フォロワーのみ、メンションした相手のみ）のほかに、サーバーが独自に持つ公開範囲を扱う。どの公開範囲が使えるか、何という名前か、どこまで届くかを知らせる共通のAPIはないので、実装ごとに見分け、各実装のソースで確かめた決まりに合わせる。

## 対象の実装と値

| 実装 | 値 | 名前 | アイコン | 見分け方 |
|---|---|---|---|---|
| kmyblue | `public_unlisted` | ローカル公開 | `cloud` | `fedibird_capabilities`の`kmyblue_visibility_public_unlisted` |
| kmyblue | `login` | ログインユーザーのみ | `key` | `kmyblue_visibility_login` |
| kmyblue | `limited`＋`limited_scope: mutual` | 相互 (投稿時点) | `arrow.left.arrow.right` | `visibility_mutual` |
| kmyblue | `limited`＋`limited_scope: circle` | サークル (投稿時点) | `person.crop.circle` | `kmyblue_circle_history` |
| kmyblue | `limited`＋`limited_scope: reply` | 限定投稿への返信 | `arrowshape.turn.up.left` | （選べない） |
| kmyblue | `limited`＋`limited_scope: personal` | 自分限定 | `book` | （選べない） |
| kmyblue | `limited`（`limited_scope`なし） | 限定投稿 | `shield` | （選べない） |
| Fedibird | `mutual` | 相互フォロー限定 | `arrow.left.arrow.right` | `visibility_mutual` |
| Fedibird | `limited` | サークル | `person.crop.circle` | `visibility_limited` |
| Fedibird | `personal` | 自分限定 | `book` | `visibility_personal` |
| Fedibird | `external` | 外部コンテンツ（自分専用） | `book` | （選べない） |
| hexadon | `unleakable` | 限定公開 | `eye.slash` | ホスト名が`hexadon.net` |
| Akkoma | `local` | ローカル | `person.2` | `pleroma.metadata.features`の`akkoma_api` |
| Pleroma | `local` | 連合なし | `person.2` | `pleroma.metadata.features`の`pleroma_api`（`akkoma_api`なし） |
| Pleroma | `list` | リスト | `list.bullet` | `pleroma_api`（`akkoma_api`なし） |

- 名前は各実装のweb UIの日本語に合わせる。PleromaのリストはPleroma-FEに名前がないので「リスト」にする
- 同じ値でも実装によって名前が違うものは、ログインしているサーバーの実装の名前で出す。ほかのサーバーの投稿もログインしているサーバーが返した値で届くため
- 宣言は宣言の一覧があるかではなく、項目ごとに見る。kmyblueの`kmyblue_visibility_public_unlisted`は、サーバーの設定で有効なときだけ入る
- glitch-socとHometownの`local_only`は公開範囲ではなく、公開範囲と組み合わせる別の制限として扱う（「ローカル限定」）。新しい投稿で選べるようにはしない
- Sciaが意味を知らない値は、今どおり生の文字列で出す

## 読む

- kmyblueとFedibirdは、独自の公開範囲を`visibility`では`public`、`private`、`direct`に置き換えて返し、本当の値を`visibility_ex`に入れる。`visibility_ex`があればそちらを読む。kmyblueは限定投稿の中身を`limited_scope`に入れるので、それも読む
- 生の値、追加の制限（`local_only`）、送り先の識別子（Fedibirdの`circle_id`、Pleromaの`pleroma.list_id`）は別々に持つ。表示の名前とアイコン、APIに送る形は、そこから別に決める
- Fedibirdの`circle_id`は、項目がないことと`null`を区別して読む。Fedibirdは自分の、返信でない限定投稿にだけこの項目を付け、値はサーバーが投稿から3日だけ持つ。項目があって`null`なら、送り先の分からないサークル投稿として扱う
- Fedibirdは相互フォローの投稿も`limited`として保存し、`circle_id`に自分のアカウントのIDを入れる。`circle_id`が自分のアカウントのIDなら、相互フォローの投稿として扱う
- Pleromaの`pleroma.list_id`は、自分の投稿でだけ返る
- `local_only`は公開範囲とは別に、投稿の公開範囲のアイコンの後ろに`network.slash`のアイコンで出す。公開範囲ごとのアイコンのスイッチでは隠さない。読み上げでは公開範囲の後ろに「ローカル限定」（glitch-socのweb UIの名前）と読む

## 届く範囲を比べる

返信、引用、予約の再投稿の付け替え、下書きをまとめるときは、届く範囲の狭いほうを選ぶ。独自の公開範囲は広さを比べられる組み合わせと比べられない組み合わせがある。

- 比べられる組み合わせなら、狭いほうにする。比べられる組み合わせは各実装のソースにある届く範囲から決め、`Status.Visibility`に持つ
- 比べられない組み合わせ（Akkomaの「ローカル」と「フォロワーのみ」など）なら、公開範囲を未選択にし、選ぶまで送れなくする。どちらを選んでも、どこかで範囲が広がるため
- 下書きをまとめるとき（「下書きを入れる」）で比べられなければ、まとめたうえで同じく未選択にする

## 返信

- 独自の公開範囲の投稿への返信は、元の値のまま送る。返信先と同じ相手に届けるため。Mastodonの4つに置き換えると、ほかのサーバーへ配送されない公開範囲（`unleakable`、`local`）がほかのサーバーのフォロワーにも届き、kmyblueの限定投稿への返信はフォロワー全員に届く
- kmyblueの限定投稿への返信では`limited`を送る。サーバーが返信先と同じ相手に届ける。`mutual`を送ると、返信した人の相互フォローに届く
- 既定との比べ方
  - 返信先と同じ相手に届ける値（限定投稿、`unleakable`、`local`）は、既定のほうが狭いと比べられるとき（既定が「メンションした相手のみ」など）だけ既定にし、ほかは元の値にする
  - そのほかの独自の公開範囲（ローカル公開、ログインユーザーのみ）は、「届く範囲を比べる」に従う。既定より広ければ既定にし、比べられなければ未選択にする
- 引用を始めるときも、返信と同じく引用元と既定から決める
- Pleromaのリスト宛ての投稿への返信は、「メンションした相手のみ」で始める。Pleromaは返信で`list`を受け付けず、どのリストかは投稿した本人にしか返らないため
- `local_only`の投稿への返信は、`local_only`のまま送る。サーバーも指定がなければ返信先から引き継ぐ
- Fedibirdの`external`の投稿には、返信、編集、削除して再投稿をメニューに出さない。Fedibirdはこの投稿への返信、この公開範囲での投稿、この投稿の編集を断る

## 新しい投稿で選ぶ

- 「対象の実装と値」で見分けられた公開範囲を、投稿欄の公開範囲のメニューに、Mastodonの4つの後ろに並べる。（選べない）としたものは出さない
- サークル（kmyblue、Fedibird）とリスト（Pleroma）は、メニューの中のサブメニューにする。サブメニューを開いたときに一覧（`GET /api/v1/circles`、`GET /api/v1/lists`）を読んで並べ、選んだサークルやリストに送る。Fedibirdはサークルをページに分けて返すので、続きを読み切る。1つもなければ「サークルがありません」（リストなら「リストがありません」）、読めなければ「読み込めませんでした」を無効の項目で出す。項目がないとサブメニューが開かず、開けなかったように見えるため
- 送り先を選ぶまで送れない。その間、公開範囲のボタンの名前を「サークルを選択」（リストなら「リストを選択」）にする。選んだら、ボタンの名前をサークルやリストの名前にする
- どちらが狭いか決められないなどで公開範囲を選び直すまで送れない間は、ボタンの名前を「公開範囲を選択」、アイコンを`circle.dashed`にし、メニューのどの公開範囲にもチェックマークを付けない
- 送る形は実装ごとに決める
  - kmyblue: `visibility`に`public_unlisted`、`login`、`mutual`、`circle`を入れる。サークルは`circle_id`も送る
  - Fedibird: `visibility`に`mutual`、`personal`を入れる。サークルは`circle_id`を送る
  - hexadon: `visibility`に`unleakable`を入れる
  - Akkoma、Pleroma: `visibility`に`local`を入れる。Pleromaのリストは`list:<リストのID>`を入れる
- 「投稿のデフォルト」の画面にも、サーバーが既定として受け付ける独自の公開範囲を並べる。kmyblueは`public_unlisted`と`login`、Fedibirdは投稿で選べる公開範囲を既定にできる

## ブースト、引用、引用できる人

- ブーストと引用ができるかは、各実装の決まりに合わせる
  - kmyblue: ローカル公開とログインユーザーのみはだれでもブーストできる。限定投稿はブーストできない
  - Fedibird: 相互フォローとサークルの投稿はブーストできない
  - hexadon: 限定公開はブーストも引用もできない
  - Akkoma、Pleroma: `local`の投稿はブーストできる。Pleromaのリスト宛ての投稿はできない
- `local`（Akkoma、Pleroma）と`local_only`（Hometown）の投稿を引用した投稿は、同じ制限を付けて送る。AkkomaとHometownは付けないと断る。Pleromaは付けなくても受け付けるが、Akkomaと分けない
- 引用できる人を「自分のみ」に決める公開範囲（フォロワーのみ、メンションした相手のみ）に、各実装で同じ扱いになる独自の公開範囲を足す
- 「公開範囲を選んでブースト」のサブメニューは、公開、ひかえめな公開、フォロワーのみのまま変えない

## 削除して再投稿

送り先を引き継げる投稿はそのまま引き継ぐ。届く人は再投稿した時点のメンバー（相互フォロー、サークルやリストのメンバー）で決まるが、画面では知らせない。kmyblueの名前の「(投稿時点)」が、メンバーは送った時点のものだと示しているため。

- kmyblueの相互フォローの投稿は`mutual`を送る。`limited`のままではサークルの指定がないとして断られる
- Fedibirdで`circle_id`が付いているものは、自分のアカウントのIDなら`mutual`、違えば`circle_id`でそのサークルに送る
- Pleromaで`pleroma.list_id`が付いているものは、`list:<ID>`でそのリストに送る
- 返信の範囲の投稿は返信先を付けて`limited`を送る
- Sciaが意味を知らない値は、元の値のまま送る
- kmyblueの自分限定は、作り直す方法がない（投稿で選べる値ではなく、限定投稿の送り先が誰もいなかった結果として付く）。メンションのない「メンションした相手のみ」は本人にしか届かないので、公開範囲を「メンションした相手のみ」にして投稿欄を開く。送り先については何も出さない
- 送り先を引き継げないサークル投稿（kmyblue、`circle_id`のないFedibird）とリスト宛ての投稿（`pleroma.list_id`のないPleroma）は、始めるときの確認の本文の末尾に「サーバーが送り先のサークルの情報を返していないため、再投稿にはサークルを選び直す必要があります。」を足す（リストなら「サークル」を「リスト」にする）。確認は1つにまとめ、ボタンは今の確認と同じにする。進めたら、公開範囲をサークル（リスト）にし、送り先は未選択にして、選ぶまで送れなくする

## 書きかけの投稿欄

- 別のアカウントに移すとき、サークルやリストのIDはアカウントごとのものなので持っていかない。本文は残し、送り先を未選択にして、選ぶまで送れなくする
- 移した先のサーバーで同じ公開範囲を使えなければ（サーバーの機能をまだ読めていなくて、使えると分からないときを含む）、[compose.md](compose.md)の「アカウントを変えるとき」の「切り替えた先で書けない下書き」と同じく、元のアカウントのまま残す。元のアカウントからログアウトしたら、本文を残し、公開範囲を未選択にして、選ぶまで送れなくする。編集、削除して再投稿、予約の再投稿の途中なら、今の決まりどおり下書きを捨てる
- 予約投稿、再送、下書きを移すときにも、追加の制限と送り先を持ち回る

## 編集

- 独自の公開範囲も今の値を見せたまま選べなくする
- `local_only`は編集で送らず、サーバーに残させる

## 外観

- 公開範囲のアイコンのスイッチは、Mastodonの4つのまま変えない。独自の公開範囲はいつも表示する（[appearance.md](appearance.md)）。kmyblueのローカル公開とログインユーザーのみも、本当の値を読むので、いつも表示する側に入る
- クラッシュの報告の「公開と未収載の投稿はURLだけを送る」は、応答の`visibility`で決める（[crash-quarantine.md](crash-quarantine.md)）
