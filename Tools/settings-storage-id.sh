#!/bin/bash
# Scia Tryに入れるbranchのビルドが使う、設定の保存先の名前を出す（docs/settings-storage.md）。scia-tryが、ビルド設定のSCIA_SETTINGS_STORAGEに渡す。
# 設定の保存の形（Packages/SciaCore/Protoと、設定のキーの一覧）がローカルのmainと同じなら、何も出さず、共有の保存先を使わせる。
# 違えば「<branch>#<番号>」を出す。番号は、そのbranchで前に入れたビルドの保存の形と比べて、互換を壊していたら1つ進め、共有の保存先からコピーし直させる。
# 前に入れたビルドの保存の形は、共通のgitディレクトリのscia-settings-storage/に、branchごとに記録する。
# 使い方: Tools/settings-storage-id.sh <commit> <branch>
set -euo pipefail

commit=$1
branch=$2
root=$(cd "$(dirname "$0")/.." && pwd)
proto=Packages/SciaCore/Proto
keys=Packages/SciaCore/Tests/SciaCoreTests/Fixtures/setting-keys.json

main=$(git -C "$root" rev-parse --verify --quiet refs/heads/main) || {
    echo "error: ローカルのmainがないので、設定の保存先を決められません" >&2
    exit 1
}
shape() {
    echo "$(git -C "$root" rev-parse --verify --quiet "$1:$proto" || true) $(git -C "$root" rev-parse --verify --quiet "$1:$keys" || true)"
}
if [[ "$(shape "$commit")" == "$(shape "$main")" ]]; then
    exit 0
fi

record="$(git -C "$root" rev-parse --path-format=absolute --git-common-dir)/scia-settings-storage/$(printf '%s' "$branch" | shasum -a 256 | cut -c1-16)"
mkdir -p "$record"
generation=$(cat "$record/generation" 2>/dev/null || echo 1)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git -C "$root" archive "$commit" "$proto" | tar -x -C "$tmp"
if git -C "$root" cat-file -e "$commit:$keys" 2>/dev/null; then
    git -C "$root" archive "$commit" "$keys" | tar -x -C "$tmp"
fi
if [[ -d "$record/proto" ]]; then
    if ! { "$root/Tools/buf.sh" breaking "$tmp/$proto" --against "$record/proto" && python3 "$root/Tools/check-settings-compat.py" "$record/proto" "$tmp/$proto" "$record/setting-keys.json" "$tmp/$keys"; } >&2; then
        generation=$((generation + 1))
        echo "branchの中で設定の保存の形の互換を壊したので、このbranchの設定を共有の保存先からコピーし直します" >&2
    fi
fi
rm -rf "$record/proto"
mv "$tmp/$proto" "$record/proto"
rm -f "$record/setting-keys.json"
if [[ -f "$tmp/$keys" ]]; then
    mv "$tmp/$keys" "$record/setting-keys.json"
fi
echo "$generation" >"$record/generation"
echo "$branch#$generation"
