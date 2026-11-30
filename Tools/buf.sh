#!/bin/bash
# 版を固定したbufを、配布元のSHA-256と合うことを確かめてから走らせる（docs/settings-storage.md）。
# 版を上げるときは、配布元のsha256.txtの値に書き換える。
set -euo pipefail

VERSION=1.75.0
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
        asset=buf-Darwin-arm64
        sum=f71b009ebd8530b12fd85b060c6c245e15d6e5110ccc8da48d8b6fa71e59330b
        ;;
    Darwin-x86_64)
        asset=buf-Darwin-x86_64
        sum=ff6d0979143c661d59178a032c57be883b2ac03dc9bf7d00ffca222b0354bd46
        ;;
    *)
        echo "error: bufを用意していない環境です: $(uname -s)-$(uname -m)" >&2
        exit 1
        ;;
esac

dir="$HOME/Library/Caches/scia-tools/buf-${VERSION}"
bin="$dir/$asset"
if [[ ! -x "$bin" ]]; then
    mkdir -p "$dir"
    tmp=$(mktemp "$dir/download.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    curl -fsSL -o "$tmp" "https://github.com/bufbuild/buf/releases/download/v${VERSION}/$asset"
    if ! echo "$sum  $tmp" | shasum -a 256 -c --status; then
        echo "error: 取得したbufのSHA-256が合いません" >&2
        exit 1
    fi
    chmod +x "$tmp"
    mv "$tmp" "$bin"
    trap - EXIT
fi
exec "$bin" "$@"
