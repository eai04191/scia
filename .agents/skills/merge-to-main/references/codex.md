# Codexでの実行

## 列の起動と待機

作業branchのworktreeを`workdir`に指定し、`exec_command`で`Tools/run merge-queue run <前提のbranch>...`を起動する。`yield_time_ms: 1000`程度で戻し、返された`session_id`を保存する。

- `session_id`が返ったら`write_stdin`で終了まで待つ。同じターンで待ち、キューに並んだだけで完了としてターンを返さない
- 各呼び出しの待機は60秒以下にし、待っている間も必要な進捗を伝える。`functions.exec`自体がcell IDを返した場合は、まず`functions.wait`でその呼び出しを完了させる。cell IDとシェルの`session_id`は別物
- 終了時の`exit_code`と最後の出力を読み、共通手順の「終わったら」へ進む。出力が長いときはファイルに保存して読んでよいが、パイプの終了コードをキューの終了コードと取り違えない
- 中断した場合は`Tools/run merge-queue status`、作業branchとmainのHEAD、実行セッションの状態を確かめてから再開する。動いている同じbranchを二重に並べない
