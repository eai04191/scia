#!/bin/bash
# 設定の保存の形（Packages/SciaCore/Proto）を、ローカルのmainと比べ、互換を壊す変更を落とす（docs/settings-storage.md）。
# 別のMacで走るmake checkには、mainがないので、make checkの入口（Tools/test-dispatch.sh）が手元で走らせる。
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
proto=Packages/SciaCore/Proto
keys=Packages/SciaCore/Tests/SciaCoreTests/Fixtures/setting-keys.json
if ! main=$(git -C "$root" rev-parse --verify --quiet refs/heads/main); then
    echo "error: ローカルのmainがないので、設定の保存の形を比べられません" >&2
    exit 1
fi
if ! git -C "$root" cat-file -e "$main:$proto" 2>/dev/null; then
    # mainに保存の形がまだ入っていなければ、比べるものがない。
    exit 0
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git -C "$root" archive "$main" "$proto" | tar -x -C "$tmp"
if git -C "$root" cat-file -e "$main:$keys" 2>/dev/null; then
    git -C "$root" archive "$main" "$keys" | tar -x -C "$tmp"
fi
"$root/Tools/buf.sh" breaking "$root/$proto" --against "$tmp/$proto"
python3 "$root/Tools/check-settings-compat.py" "$tmp/$proto" "$root/$proto" "$tmp/$keys" "$root/$keys"
