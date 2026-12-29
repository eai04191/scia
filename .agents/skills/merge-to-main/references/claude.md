# Claude Codeでの実行

## 列の起動と待機

作業branchのworktreeで`Tools/run merge-queue run <前提のbranch>...`をBashの`run_in_background`で起動する。T3 Codeでは返されたIDを`t3_background_wait`の`taskIds`に渡す。並んだことを伝えてターンを終え、完了通知を受けたら出力と終了コードを読み、共通手順の「終わったら」へ進む。
