#!/bin/bash
# lldbを、makeでビルドしたアプリのソースの行が出るように起動する。引数はそのままlldbに渡す。
# makeのビルドはコンパイルキャッシュのために、デバッグ情報のソースのパスを、アプリは/^wt/（worktreeのルート）、パッケージは/^src/（パッケージのフォルダー）に置き換えて書く（Config/Cache.xcconfig）。
# lldbは同じ/^srcに並べた戻し先から、ファイルがあるほうを選ぶので、パッケージのフォルダーをすべて並べる。
# 使い方: Tools/lldb.sh -p <pid> --batch -s <コマンドのファイル>
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
map="/^wt \"$root\""
for package in "$root"/Packages/*/; do
    map+=" /^src \"${package%/}\""
done
exec xcrun lldb -O "settings set target.source-map $map" "$@"
