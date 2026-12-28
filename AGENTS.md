# AGENTS.md

SciaはストリーミングAPIでタイムラインが流れるiOS向けMastodonクライアント（将来macOS対応）。設計の判断基準は[docs/vision.md](docs/vision.md)、今後の作業順序は[docs/roadmap.md](docs/roadmap.md)、デバッグURLは[docs/debug-urls.md](docs/debug-urls.md)、テスト振り分けは[docs/test-dispatch.md](docs/test-dispatch.md)にある。

## 進め方と運用

- worktreeでの作業はagentに任されている。ユーザーに戻るのは、ユーザーが判断しないと先へ進めないときと、依頼を終えたときだけにする。グローバル指示の「答えるだけにして着手の同意を待つ」は、このリポジトリのworktree作業には当てはめない
- `project.yml`がXcodeGenの正（`Scia.xcodeproj`と`App/Info.plist`は生成物）。`Packages/SciaCore`はUI非依存ロジック、`App/Sources`は描画の薄い層
- `make lint`（SwiftLint + SciaLint + 造語/読点検査）、`make test-tools`（Goツールテスト）、`make build`、`make test`、`make check`、`make strings`（文言変更後にString Catalog更新）
- agentのシェルでは、ビルドとテストは別のMacで走る（docs/test-dispatch.md）。`make`はそのまま打ち、`swift build`や`swift test`は`Tools/run test-dispatch remote -- <コマンド>`で頼む。SciaCoreのテストだけなら`Tools/run test-dispatch remote test-core --filter <正規表現>`（`--filter`は`swift test`と同じ。省くと全部）。アプリをビルドするターゲット（`make build`、`make strings`、`make warnings`、`SIM`か`ONLY`を付けた`make test`など）だけは、まだ打ったMacで走る。コンパイルできるかを見るだけなら、`Tools/run test-dispatch remote -- make build`で頼む
- `README.md`・`FEATURES.md`・`PRIVACY.md`・`docs/server-compatibility.md`は人間向け文書（`README.md`/`FEATURES.md`は人の承認が必要）
- docs・コメント・commit messageに書く理由は、ユーザーが示したもの・コードや実動で確かめた事実・技術的制約に限る。agentが推測した理由（ユーザーの使い方の見込み等）は書かない
- 引き継ぎメモは元checkoutの`.handoff/`に置き、worktree内には置かず作業後に消す。言い方を指摘されたら`Tools/coined-words.json`へ足す
- detached HEADで実装を始めるときは、同じHEADに変更目的を表す`feat/`・`fix/`・`chore/`等のbranchを作ってから作業する。`claude/<random>`のようなランダム名なら作業開始時に`git branch -m`で意味の分かる名前に変える。新しいworktreeに`Config/Local.xcconfig`・`Config/CacheLocal.xcconfig`がなければ元checkoutから存在する分だけコピーする
- subagentの別worktreeからcommitを取り込んだら、`git cherry HEAD <branch>`の全行が`-`であることと未追跡含め差分が空であることを確認し、`--force`なしで`git worktree remove`と`git branch -D`で消す
- commit messageはConventional Commits（使う人向けは`feat:`/`fix:`/`perf:`、開発用は`feat(dev):`等）。pushはユーザーが行うためagentはcommitまでで止め、mainへのマージは`merge-to-main`スキル明示起動時のみ行う

## 設計判断（自動検査で捕捉できない基準）

- 別の機能の画面や内部コンポーネントを描画再利用のためだけに直接参照せず、共通コンポーネントへ分離する
- 非決定的な外部依存（時刻、時間経過、乱数、UUID、通信、ファイル、OS状態）は境界で注入する。時間制御は`any Clock<Duration>`（期限計測は`stopwatch(on:)`）、日付はクロージャで受け取る
- 画面骨格・スクロール・入力・ジェスチャーはUIKit、それ以外の表示コンポーネントはSwiftUI＋`UIHostingController`を優先検討する。UIKitの動きは`UIView.animateSpring(duration:bounce:in:)`または`UISpringTimingParameters(duration:bounce:)`を使う
- サーバー上限のうちAPIで返らない値（メモ・通報文字数など）はクライアント側で固定せず、サーバーのエラー理由を表示する
- Mastodon APIはまず公式仕様どおりに送り、互換実装の差異は必要時に個別対応してテストを残す
- 好みで決まる外観値は`AppearanceCatalog`、動きや間合いの値は`TuningCatalog`へ追加しハードコードしない
- `TimelineStore`の状態はストアのプロパティではなく`TimelineStore.State`に足す
- 状態を追いたい画面は`AppDependencies.stateDumps`へ登録し、調査イベントは`SciaLog`のinfo以上で出す

## 文言の判断基準

- 名前・ハンドル・数・日時を埋める文言は、値を受け取って文を丸ごと返す関数にする（文の一部を結合しない）。色や書体を変える範囲は`PostTexts.EmphasizedText`・`TextLists.split`・`TextLists.fill`で扱う
- 同じ種類のアイテムの列挙は`TextLists.items`（UIKitは`ListSeparator.attributedString`、SwiftUIは`ItemListText`、文字のみは`TextLists.plain`、読み上げは`TextLists.joined`）、1つの対象に付く種類の違う情報の1行結合は`TextLists.attributes`（「・」区切り）を使う
- 画面には次の操作に要る言葉だけを置き、見出しの言い直しや飾りアイコンを置かない。引用は`“”`、完了状態は「済み」、画像以外は「メディア」、操作の結果は受け身、VoiceOverの`accessibilityHint`は句点で終える
- 投稿がサーバーのフィルターに該当することは文言・コメント・テストすべて「一致する」と書く（「当たる」は使わない）
- 文言を書いたり変えたりしたら、報告に旧→新をすべて並べる
- 技術用語はそのままカタカナ・英語で書き、素朴な和語に言い換えない

## 手触り・コメント・テストの判断基準

- 画面はどのコマを止めてもそのまま人に見せられる1枚かで判断する。動きはチューニングで時間を伸ばしたうえで途中に割り込み操作を送って確かめ、複製ビューを動かすトランジションは動き始めと着地の両端を録画で確認する
- 特定端末や条件（iPad・iPhone Duo・ダークモード等）に限る不具合はその中だけを変えて直し、他端末への影響がないことも確かめる
- コメントはコードから読み取れない固有の制約（OS不具合対処、呼び出し順、変えてはいけない値）だけを書く。処理の言い直しや経緯は書かない
- 変更した処理をモックに差し替えて呼ばれ方だけ確認するテストや、固定文言を書き写して比べるだけのテストは書かない
- 画面に関わる作業の報告には画像を添えるか`画像なし: <理由>`を書く
