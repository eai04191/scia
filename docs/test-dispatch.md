# ビルドとテストの振り分け

agentのビルドとテストは、Tailscaleでつないだ別のMacの枠で走らせる。ユーザーが手元のMacで作業している間、agentのビルドとテストで重くならないようにするため。

どれも入口の`Tools/run test-dispatch`を通る。別のMacで動くのは`Tools/run remote-test-worker`。

シミュレーターを触って確かめる作業は、手元の端末で行う。agentのシェルでは端末に入れるアプリも別のMacでビルドし、通ったらすぐに受け取って、手元でビルドしたときと同じ場所に置く。`make check`、`make test`、`make check-test`が通ったら、そのビルドのアプリを`DerivedData/checked/Scia.app`に、確かめたtreeを`DerivedData/checked/tree`に置く（`Tools/run keep-checked-app`）。

入口は手元の`Config/Local.xcconfig`の`DEVELOPMENT_TEAM`を別のMacへ渡し、別のMacは作業コピーの`Config/Local.xcconfig`に書いてビルドする。`application-identifier`が手元のビルドと違うと、受け取ったアプリが手元のキーチェーンのログイン情報を読めないため。

## agentのシェル

Claude Codeのsessionが始まるとき、SessionStartのhook（`Tools/run agent-shell`）が、シェルのPATHの先頭に`make`、`swift`、`swiftc`、`xcodebuild`、`xcrun`の代わりのコマンド（`Tools/internal/agentshim`）を置く。subagentとWorkflowのagentのシェルにも届く。

| 打ったもの | どうなるか |
|---|---|
| `make lint`、`make test-lint`、`make setting-keys`、`make proto`、`make check-proto`、`make menu-editor`、`make test-core`、`make test-memory-cache`、`make test-release` | 別のMacで走る。書き換わったファイルは手元に届く |
| `make build`、`make strings`、`make warnings`、`make check-strings`、`make index-lint`、`make build-release-strict` | 別のMacで走る。アプリと、書き換わったファイルが手元に届く |
| `make check`、`make test`、`make check-test` | 別のMacで走る。いつも同じ形で走らせるので、次の2行のほかの変数を付けると失敗にする。`SIM`か`ONLY`を付けた`make check-test`は、`make check`のあとに、次の2行の`make test`を走らせる |
| `ONLY`を付けた`make test` | 別のMacの端末（手元の`Scia 1`〜`4`と同じ機種）で走る。端末は借りなくてよい。アプリ、落ちた回のxcresult、テストが書いたファイルが手元に届く |
| `SIM`を付けた`make test`、番号の付いた端末のほか（iPad、iPhone Duo）を借りて`ONLY`を付けた`make test`、`make promo`、`make readme-screenshots`、`make scenario-*` | コンパイルだけが別のMacで走り、残りは手元の端末で走る |
| `make archive`、`make testflight`、`SIM`に実機を渡した`make promo` | 手元で走る。署名に使う証明書が手元にしかないため |
| `make check-here`など、入口やほかのターゲットが走らせるターゲット | 止まり、代わりに打つターゲットが出る |
| `swift build`、`swift test`、`swift run`、2ファイル以上の`swiftc` | 止まり、別のMacで走らせるコマンドが出る |
| `xcodebuild`のビルドとテスト、`Tools/run promo-record`のような、中で`xcodebuild`を使うもの | 止まり、コンパイルだけを別のMacで走らせるコマンドが出る（「アプリをビルドする」の`remote-build`） |
| シミュレーターのツールの`build` | 止まり、代わりに打つコマンドが出る |
| `make test-tools`、`make generate`などの、Swiftをコンパイルしないターゲット、`swift --version`、`swift package show-dependencies`、`xcodebuild -version`などの照会、`xcodebuild -exportArchive`、1ファイルだけの`swiftc`、`swift <ファイル>` | 手元で走る |

PATHを通らない呼び出し（`/usr/bin/swift`、`zsh -l`や`env -i`の中）とシミュレーターのツールは、PreToolUseのhook（`Tools/run sim-lease-guard`）が止める。打たれた文面と、それが走らせるシェルスクリプトの中身を読む。Codexと、Claude Codeのターミナルのツールのシェルにはこのコマンドが届かないので、hookが`make lint`なども止め、別のMacで走らせるコマンドを出す。このコマンドが届かないシェルでは、Pythonなどのスクリプトの中から起動したビルドは止まらない。

動いているsessionのworktreeにこの仕組みを取り込むと、シェルのhookはすぐに働く。代わりのコマンドがシェルに届くのと、`Monitor`、ターミナルのツール、シミュレーターのツールの`build`が止まるのは、sessionを始め直したあと。それまでは`make lint`なども止まり、別のMacで走らせるコマンドが出る。

ユーザーのターミナルでは`SIM`も`ONLY`も付けない`make check`、`make test`、`make check-test`が別のMacで走り、ほかはその場で走る。GitHub Actionsと別のMacの中で打ったものは、すべてその場で走る。

代わりのコマンドと入口を置く場所は共有の`.git`の`scia-agent`。作業ツリーに置くと、これより前のcommitをcheckoutしている間は本物が走るため。mainの`Tools`からビルドし、mainの`Tools`が変わったら、次にsessionが始まるときに入れ替える。

コンパイルするターゲットを足したら、扱いを`Tools/internal/buildcommand/make.go`の表に書く。書いていなければ、`make test-tools`が落ちる。表にないターゲットは走らせるコマンドを`make --dry-run`で調べて、扱いを決める。`swift`でコンパイルするなら別のMacで走らせ、`.gitignore`の対象に書いたものは手元に返さない。`xcodebuild`だけなら`remote-build`と同じ形で走らせる。

## コマンドを別のMacで走らせる

```bash
Tools/run test-dispatch remote -- swift test --package-path Packages/SciaCore --filter ProfileModelTests
```

今いる場所の作業ツリーを、commitしていない変更も含めて送り、別のMacの同じ場所で`--`のあとのコマンドを走らせる。出力は走りながら返り、終了コードはコマンドのものになる。枠が空いていなければ、空くまで待つ。送る中身は500MBまで。

- 2つ以上のコマンドは`remote -- sh -c 'swift build --build-tests && swift test --skip-build --filter A'`のように1つの依頼にまとめる。依頼と依頼の間に、ほかのworktreeの依頼が同じ作業コピーでビルドすることがあるため、前の依頼のビルドは次の依頼では使えない。`swift test --skip-build`だけの依頼はビルドから走らせ、`xcodebuild test-without-building`だけの依頼は失敗にする
- 環境変数は`--`のあとに`<名前>=<値>`で書く。送る中身のSwiftのコード（`environment["…"]`と`getenv("…")`）かMakefile（`$(…)`）が名前で読むものと、`TEST_RUNNER_`で始まるものは、今のシェルに設定されていれば書かなくても渡す。ほかの環境変数は渡さない
- コマンドと環境変数に書いた手元のリポジトリのパスは、別のMacの作業コピーのパスに置き換える
- コマンドが書き換えたり、足したり、消したりしたファイルは、通ったときだけ手元に反映する。送ったあとに手元の同じファイルが変わっていて反映できなければ、どのファイルも反映せずに失敗にし、差分を置いた場所を出す
- `.gitignore`の対象は、アプリをビルドするターゲットの結果のほかは、送らず、受け取らない。その結果が届くのは、`make build`などを直接打ったときと、`--`のすぐあとに書いたときだけで、`sh -c`などの中に書くと届かない。送るものは`--include <パス>`、受け取るものは`--output <パス>`で、`--`の前に1つずつ書く。`--include`のものは、走り終えたら別のMacから消す。`--output`のものは、走らせる前に別のMacから消しておき、落ちた回でも、作られていれば受け取る。手元の前のものと丸ごと入れ替えるので、`DerivedData`そのものは渡せない。`swift build`で作ったプログラムを手元で使うなら、`--output <パッケージ>/.build/debug/<名前>`で受け取る
- gitのリポジトリの外からは、送る範囲を`--root <フォルダー>`で渡す。`.build`、`.swiftpm`、`DerivedData`と、範囲の中の`.gitignore`の対象を除いて、その下を全部送る。相対パスで参照するほかのパッケージも入るフォルダーを選ぶ。Sciaの複製の中では省くと複製の全体を送る。ホームや一時フォルダーのいちばん上は、広すぎるので断る。離れた2つのフォルダーのファイルを使うコマンドは頼めないので、作業ツリーの中の、`.gitignore`の対象でない場所に集める
- 入口のあるworktreeの外からは、`<worktree>/Tools/run test-dispatch remote …`のように入口をフルパスで呼ぶ。`swift … --package-path <パス>`は、そのパスのあるリポジトリを送る

30分で終わらなければ止める（`make check`などは60分）。テストを動かすプロセスが60秒たっても終わらず、その間何も出力しなければ、固まったとみなして止める。`make check`などの中のテストと、手元の枠で走るテストは、出力を見分けられないので、10分続いたら止める。

別のMacからビルドの結果を受け取る速さが毎秒5MBを下回ったら、そのことと、通信が中継を通っているかを確かめるコマンドを出す。

| 終了コード | 意味 |
|---|---|
| 69 | 別のMacに届かない（`remote check`、`remote test`、`remote check-test`だけ） |
| 70 | 空きの不足や、作業コピーを更新できないなど、別のMacの側の都合で走らせられなかった。理由を1行出す |
| 75 | 枠が空いていないか、貸し出しを止めている（`remote check`、`remote test`、`remote check-test`だけ） |
| 124 | 時間の上限を超えたので止めた |
| ほか | コマンドの終了コード |

`remote check`、`remote test`、`remote check-test`は、枠が空くのを待たず、手元のMacでも走らせない。

### アプリをビルドする

`make build`のアプリは`DerivedData/Build/Products`の、手元でビルドしたときと同じ場所に届く。先に頼んだビルドがあとから終わっても、あとに頼んだビルドのアプリは置き換えない。手元でビルドしている間に届いたアプリは、手元のビルドが終わってから置く。受け取れなければ、ビルドが通っていても失敗にする。`SIM`を付けた`make test`が走っている間に、あとに頼んだビルドのアプリが届いたら、どちらをテストしたのか分からないので、通ったものとして記録せずに失敗にする。

- `make check-strings`と`make index-lint`は、同じ依頼の中でビルドしてから走らせる。前の依頼のビルドはほかのworktreeのものに変わっていることがあるため
- `ONLY`を付けた`make test`で、テストがアプリの一時フォルダーに書いたファイルは、`DerivedData/test-files`に届く。前の回の分は消す。ほかの場所に書いたものは届かない。`TEST_RUNNER_…`で、送る中身に入らない手元の場所（作業ツリーの外か、`.gitignore`の対象）を渡すと、走らせずに失敗にする。落ちた回のxcresultは`DerivedData/Logs/Test`に届く
- 複製や、この仕組みより前のcommitをcheckoutした場所でも、同じように打てる。ただし`test-here`のない2026-11-09より前のcommitで`ONLY`を付けるなら、端末を借りて`SIM`も付ける

`make`のターゲットにない`xcodebuild`のビルドとテストは、`remote-build`で頼む。`--`のあとのコマンドは手元で走り、その中の`xcodebuild`のコンパイルだけが別のMacで走る。その中のほかのビルドの扱いは、agentのシェルで打ったときと同じ。できたものは`-derivedDataPath`で渡した場所に届き、テストは手元の端末で走る。渡せるのは`.gitignore`の対象の場所だけで、省くと失敗にする。`--root`と`--include`は`remote`と同じ。

作業ツリーの外や`DerivedData`の下にあるプロジェクトは、そのフォルダーに移り、`--root <フォルダー>`を付けて頼む。`-xcconfig`などに渡すファイルも、そのフォルダーの下に置く。Sciaの`.gitignore`は`*.xcodeproj`を除くので、作業ツリーの中に作ったプロジェクトは`--include <プロジェクト>`で送る。

`remote-build`では、`xcodebuild`が走るたびに、そのときの中身と`--include`のものを送る。ソースを書き換えながら`xcodebuild`を繰り返すスクリプトも、手元で走らせたときと同じ結果になる。`SIM`を付けた`make test`や`make scenario-*`のような`make`のターゲットは、打ったときの中身を最後まで使う。

テストの端末は`Tools/run sim acquire`で借りる。`-destination`に端末の名前だけを渡すと、いちばん新しいiOSの端末しか見つからないので、`Tools/run sim destination`の出力を渡す。`Scia.xcodeproj`は手元のテストにも要るので、なければ先に`make generate`で作る。

```bash
Tools/run test-dispatch remote-build -- xcodebuild -project Scia.xcodeproj -scheme Scia -destination "$(Tools/run sim destination '<借りた端末>')" -derivedDataPath DerivedData/<名前> test
```

証明書で署名するビルドは、証明書が別のMacにないので、`make archive`、`make testflight`、実機の`make promo`のほかは、agentのシェルではできない。実機向けのビルドも、`MAC_SIGN_IDENTITY`を付けた`make mac-build`も同じ。実機向けにコンパイルできるかは`-destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO`を付けて確かめる。

`Tools/run lldb`は、調べるアプリが別のMacでビルドしたものなら、行のブレークポイント、変数の表示、Swiftの式に要るデバッグ情報を受け取って`DerivedData/symbols`に置く。最初の1回は30秒ほどかかる。`expr -l objc`だけなら受け取らない。コンパイルキャッシュを使わないビルドのアプリでは、Swiftの式を初めて使うときに`Ignoring missing VFS file`の警告が2つ出るが、式は使える。別のMacには最近ビルドした10個ほどのアプリの分が残っている。残っていなければ、ビルドし直して入れ直す。

### SciaCoreのテストだけを走らせる

SciaCoreのテストを書きながら繰り返し走らせるときは、次の形でも頼める。落ちたテストの名前と理由、コンパイルエラー、テストが出力した行だけを返す。

```bash
Tools/run test-dispatch remote test-core --filter ProfileModelTests
```

- `--filter`は`swift test`の`--filter`と同じで、`SciaCoreTests.<スイート>/<テスト>()/<ファイル>:<行>:<列>`に対する正規表現を渡す。複数渡すと、どれかに一致するテストを走らせる。省くと、SciaCoreのテストをすべて走らせる
- `make test`の`ONLY`とは別のもの。`ONLY`はXcodeのテストの識別子で、端末で走らせる
- `--filter`に一致するテストがなければ、落ちた回と同じく2で終わる（`swift test`は0で終わる）
- 落ちた回の出力の全文と添付は、`make check`と同じく`DerivedData/test-logs`に届く

## 順番と枠

依頼は次の順に走らせる。同じ種類の中では頼んだ順。

1. mainへの取り込み（`Tools/run merge-queue`）。待たせると、mainへ入れる処理の全体が止まるため
2. 短いもの（`make build`、`make lint`、`ONLY`を付けた`make test`など、次の3つのほかの`make`のターゲットと、`remote -- <コマンド>`、`remote-build`、`remote test-core`）
3. 長いもの（`make check`、`make test`、`make check-test`）

別のMacの枠は`SCIA_REMOTE_SIMS`の端末が1台ずつ付いた枠と、端末の付かない短いもの専用の枠2つ。短いものは、専用の枠が空いていなければ、端末の付いた枠も使う。mainへの取り込みが待っている間は使わない。`ONLY`を付けた`make test`は、端末の付いた枠だけを使う。

待っている依頼は共有の`.git`の`scia-test-slots/waiting`にチケットを置く。枠の種類ごとに、それを使える依頼のうち先頭のものが別のMacにつなぎ、枠が空くのを待つ。枠が取れたらチケットを外し、次の依頼に番を譲る。チケットの名前の形は`Tools/internal/testdispatch/queue.go`にある。Ctrl-Zで止まっている依頼は飛ばす。

## 手元のMacで走らせるとき

別のMacが使えないときだけ、手元の2つの枠で、同じ順に走らせる。このときは手元で走らせることを1行出す。時間の上限は別のMacと同じ。入口が強制終了しても、走らせたコマンドを止め終わるまで枠を空けない。

- 別のMacに1分たっても届かないとき。直前まで届いていれば、1分の間は接続を繰り返す。それより前から届いていなければ、待たずに手元で走らせる
- 別のMacが貸し出しを止めているか、電源につながっていないとき
- `SCIA_REMOTE_TEST=local`を付けたとき。agentのシェルでは使えない

走っている途中で接続が切れたり、貸し出しを止めて中断されたりしたときも同じ。接続が戻ったら、別のMacに残っている前の回を止めてから、最初から走らせる。走っている途中で3回切れた依頼は、手元で走らせる。

手元のコンパイルに使うのは今の作業ツリーで、打ったときの中身ではない。`SIM`を付けた`make test`などを打ったあとに作業ツリーが変わっていれば、手元ではコンパイルせずに失敗にする。コンパイルを始めたあとに変わった回は、通ったものとして記録しない。

`scia-remote-test.conf`がない環境（GitHub Actions、cloneした人のMac、別のMacの作業コピーの中）では、どれも枠を取らずにその場で走らせる。

落ちたテストはもう一方のMacで走らせ直さない。

`make check`と`make check-test`は、順番を待つ前にローカルで、設定の保存形式をローカルのmainと比べる（`make check-settings-compat`、docs/settings-storage.md）。別のMacの作業コピーにはmainがないため。

ユーザーのターミナルで打った、`SIM`か`ONLY`を付けた`make test`は、枠を取らずに手元の端末で走らせる。

## 別のMacでの実行

作業ツリーのtreeのうち、作業コピーが前に受け取った中身にないものだけを送る（`git pack-objects --thin`）。受け取った側で同じtreeになることを確かめてから走らせる。`make check`などが通ったらローカルの`.git/scia-check/`にそのtreeを記録するので、mainのhookはローカルで通したときと同じように扱う。

入口とworkerは1本のsshの標準入出力でやり取りする（`Tools/internal/remotejob`）。workerは入口と同じソースからビルドし、中身のハッシュを名前にして`~/scia/workers`に置く。同じものがあれば送らない。

作業コピーは枠ごとに分ける。端末の付いた枠は`~/scia/tree-<番号>`、短いもの専用の枠は`~/scia/quick-<番号>`、mainへの取り込みは`~/scia/tree-queue`。Sciaでない中身は`~/scia/<枠>.projects`の下に、手元のフォルダーごとに分けて置く。空いている枠が同じ種類で2つ以上あれば、同じ場所からの依頼を最後に走らせた枠を選び、残っているビルドを差分ビルドに使う。短いものは、端末の付いた枠にビルドが残っていても、空いている専用の枠を先に使う。

SciaLintのビルド（`Tools/run scia-lint-tool`）がまだない作業コピーは、`~/scia/scia-lint`のものを共有する。最初のビルドに3分あまりかかるため。

アプリのコンパイルキャッシュ（`Config/Cache.xcconfig`）は、短いもの専用の枠が`~/scia/cache`のものを共有する。上限は3GB。端末の付いた枠、mainへの取り込み、`make index-lint`は使わない。キャッシュから戻したファイルのインデックスは前の中身のまま残り、使わないプロパティの検査（`make index-lint`。`make check`と`make check-test`にも入っている）が間違うため。

手元からの合図が30秒届かなければ、頼んだ側がいなくなったとみなして、走っているコマンドを止めて枠を空ける。作業コピーを用意できなかった枠は飛ばしてほかの枠で走らせ、その作業コピーは次に使うときに作り直す。

2台のXcodeのバージョンが違うときは、依頼のたびに両方を1行出す。

落ちた回のxcresultと出力の全文は、別のMacの`~/scia/results/<依頼のID>`に移し、入口がローカルの`DerivedData/test-logs`へ受け取って別のMacの分を消す。xcresultは`failed-<時刻>`、SciaCoreのテストの添付は`failed-attachments-<実行ごとの識別子>`、出力の全文は`remote-output-<依頼のID>`に入る。受け取れなければ別のMacに7日残る。

`make check`で並べて走らせるlintとmacOSのテストは、対象ごとに`DerivedData/check-logs/<対象>.log`へ書く。落ちた対象は`==== 落ちた: <対象>`から`==== ここまで: <対象>`の間に、ログ全体から選んだ失敗の行とログの末尾を入れた区間を`<対象>.failed`に書き、並べた対象が全部終わってから出す（`Tools/run check-logged`）。別のMacもこの間の行をそのまま返す。

### 証明つきのレビューから頼まれたとき

`codex-proof-review`の中のCodexは、別のMacにつなぐSSHの秘密鍵を読めないsandboxの中で走る。sandboxの外で`Tools/run test-dispatch serve <複製> <フォルダー>`を動かしておき、Codexが呼んだ`swift`のビルドとテストを、短いものとして順番に並べる。

`serve`は渡されたフォルダーの`bin`に`swift`、`swiftc`、`xcodebuild`、`xcrun`の代わりになるコマンド（`Tools/internal/agentshim`）を、隣に依頼を受けるUnixソケットを置く。代わりのコマンドはコンパイルしない呼び出しを本物へ渡し、`swift`のビルドとテストをソケットへ頼む。

複製の中身と、届いた依頼は信用しない。

- 手元で複製を読むgitは複製のほかのファイルを読めないsandboxの中で走らせる（`readerProfile`）。複製の`.git`の設定とhook、`Tools/run`、`Makefile`は、sandboxの外では使わない
- 別のMacではホームの下を読み書きできず、launchdにも登録できないsandboxの中で走らせる（`proofProfile`）。ホームと一時フォルダーと作業コピーは、複製ごとに分ける。`KeychainCredentialStoreTests`と`TestScratchTests`は、キーチェーンと設定の保存先に届かないので落ちる
- 書き換わったファイルの差分は、代わりのコマンドがsandboxの中で反映する
- 別のMacで走らせられないときは、`serve`が手元の枠だけを取り、代わりのコマンドがsandboxの中で本物の`swift`を走らせる

### 別のMacの片付け

- 作業コピーのビルドの結果（`DerivedData`と`.build`）は、合わせて8GBを超えたら、4GBに収まるまで消す。作業コピーは受け取った中身で置き換えるが、`.gitignore`の対象は残すので、消さないと溜まり続ける。結果を返したあと、枠ごとに1時間に1回だけ測る
- Sciaでない中身の作業コピーは、枠ごとに新しく使ったものから2つ残す。1つに残すビルドの結果は2GBまで
- 走らせる前にディスクの空きが10GBを切っていれば、1時間より前の`~/scia/symbols`と`~/scia/apps`（この仕組みより前の入口が使う）を消し、使われていない枠のビルドの結果を、長く使っていない枠から順に消す（`Tools/internal/remoteworker/cleanup.go`）
- `Tools/run lldb`で使うデバッグ情報は、手元に返したアプリの分を`~/scia/symbols`に、新しいものから10個のアプリの分だけ残す。1つのアプリで140MBほど
- 端末を使う回では初めに端末のキャッシュを片付ける（「端末のキャッシュの片付け」）。`boot()`が起動し直す

## 手元の端末

手元で走らせる`make test`の端末は、そのworktreeが借りていれば、貸し出しの期限を延ばしてそれを使い、終わっても返さない。借りていなければ入口が借りて、ほかのworktreeが使ったあとなら設定を既定に戻し、終わったら返す。

## 端末のキャッシュの片付け

端末の中にiOSが溜める次のキャッシュは、合わせて4GBを超えていたら中身を消す（`Tools/internal/simcache`）。起動していれば一度終了させ、状態がShutdownになったことを確かめてから消す。起動中に消してよいかは確かめていない。

- `Library/Caches/com.apple.coresymbolicationd`
- `Library/Application Support/com.apple.PosterKit/temp`
- `Library/Application Support/PRBPosterExtensionDataStore`（壁紙が初期状態に戻る）
- `var/db/diagnostics`

別のMacでは回の初めに、手元では`Tools/run sim acquire`がそのworktreeのまだ借りていない端末を貸すときに、起動を待つ前に片付ける。同じworktreeが借りたままの端末は、使っている途中のことがあるので触らない。

`simctl erase`は使わない。「別のMacの準備」で作ったキーチェーンや、端末のログインも消えるため。

## 貸し出しを止める

別のMacで`touch /Users/Shared/scia-runner-paused`を走らせると、新しい依頼を受け付けず、走っているテストを中断してシミュレーターも止める。再開は`rm /Users/Shared/scia-runner-paused`。

シミュレーターは、回が終わっても次の回のために起動したままにする。回が終わったあとは、バックグラウンド処理が貸し出しが止まったかを3秒ごとに確認し、止まっていたらシミュレーターを終了する。

## 設定

worktreeどうしで共有する`.git`の共通ディレクトリに`scia-remote-test.conf`を置く。

```bash
SCIA_REMOTE_HOST=runner@<別のMacのTailscale IP>
SCIA_REMOTE_KEY=$HOME/.ssh/<鍵>
SCIA_REMOTE_SIMS=('Scia Remote 1' 'Scia Remote 2')
```

## 別のMacの準備

- XcodeとiOSランタイムのバージョンをローカルと揃え、`brew install xcodegen swiftlint go mobai-app/tap/simslim`で入れる。Goは1.25以降を使う
- テスト専用の通常ユーザー`runner`を作り、ローカルの公開鍵を`authorized_keys`に登録する
- `/etc/ssh/sshd_config.d/000-scia.conf`を次の内容で置いてから、「リモートログイン」をオンにして`runner`だけを許可する

  ```text
  AllowUsers runner@<手元のMacのTailscale IP>
  AuthenticationMethods publickey
  PasswordAuthentication no
  KbdInteractiveAuthentication no
  PermitRootLogin no
  ```

- `runner`で、`security create-keychain -p '' login.keychain`、`security default-keychain -s login.keychain`、`security list-keychains -d user -s login.keychain`、`security set-keychain-settings login.keychain`を走らせる。GUIセッションがないとログインキーチェーンができず、SciaCoreのKeychainのテストが落ちる
- `runner`で、`xcrun simctl create 'Scia Remote <番号>' com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro`で、`SCIA_REMOTE_SIMS`の端末を作る。ランタイムを省くと、入っているうちで一番新しいiOSになる
- `runner`で、作った端末ごとに`simslim on <UDID> --except photos`を走らせる。ローカルの`Scia 1`〜`4`と同じく、メモリを減らすため

## 落ちたテストの記録

- `make test`の記録: 全部を走らせると、`DerivedData/test-logs/watch-<時刻>`に実行中の負荷（`load.log`）と、30秒たっても終わらないSciaCoreのテストのスタック（`<テストの名前>-<ハッシュ>.sample.txt`。名前の英数字のほかは`_`になるので、どのテストかは末尾の`test:`の行で見る）が残る。落ちた回の`.xcresult`と、その回の`watch-<時刻>`のコピーは、`DerivedData/test-logs/failed-<時刻>`に残る
- テストが落ちたら、`DerivedData/test-logs/failed-<時刻>`のxcresultを`xcrun xcresulttool get test-results tests --path <xcresult>`で読む。別のMacで走った分もローカルのここに届く。式の実際の値は`make test`の出力に残らず、ここにある。落ちたテストの前後のアプリのログ（`SciaLog`）は、`xcrun xcresulttool export diagnostics --path <xcresult> --output-path <フォルダー>`で取り出した`StandardOutputAndStandardError.txt`にある（`get log --type console`では出ない）

### 失敗時の共通診断

`.scratch`と`.stallLimit`のテストでは、最初の失敗時に`failure-diagnostics.txt`をSwift Testingの添付ファイルとして残す。OS、CPU数、失敗を記録したスレッドのスタックと、`Gate`・`TestClock`・`waitUntil`の履歴が入る。履歴は直近128件を残し、それ以前の件数を表示する。各待機オブジェクトの最後の状態は、履歴から外れても残る。並列のテストケースは別々に記録する。

`.scratch`ではその時点で残っている登録済みのファイルと設定のplistも、削除する前に添付する。`scratch-files.txt`が添付名と元のパスの対応表で、読み取れなかったファイルの理由もここに残る。テストがすでに削除したファイルは復元しない。シンボリックリンクは添付しない。

`make test-core`と`make test-release`の添付は`DerivedData/test-logs/failed-attachments-<実行ごとの識別子>/`、Xcodeで走るテストの添付はxcresultに入る。`swift test`を直接使うときは、先に保存先を作って`--attachments-path <保存先>`を渡す。指定しないとSwift Testingが添付を破棄する。Release testのCIでは、失敗時にログと添付を`release-test-diagnostics` artifactへ保存する。

`.scratch`も`.stallLimit`もないテストには、Swift Testingの公開APIで一括の失敗ハンドラーを設定できない。`waitUntil`のタイムアウトでは設定によらず失敗を記録したスレッドのスタックを出すが、その場合は待機オブジェクトの履歴を収集しない。スタックは停止中の全asyncタスクの履歴ではなく、失敗を報告した時点のもの。プロセス全体が止まった場合は、既存のwatchスクリプトが採るスタックを使う。
