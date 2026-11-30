#!/bin/bash
# 設定の保存の形（.proto）からSwiftのコードを生成し、生成したものが合っているかを調べる（docs/settings-storage.md）。
# 使い方:
#   Tools/proto.sh generate <.protoのフォルダー> <生成先>
#   Tools/proto.sh check <.protoのフォルダー> <生成先>   書き方の検査と、生成し直したものがcommitしたものと同じか
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
buf="$root/Tools/buf.sh"

plugin() {
    swift build --package-path "$root/Packages/SciaCore" -c release --product protoc-gen-swift --quiet >&2
    echo "$(swift build --package-path "$root/Packages/SciaCore" -c release --show-bin-path)/protoc-gen-swift"
}

generate_into() {
    local proto=$1 out=$2 path
    path=$(plugin)
    "$buf" generate "$proto" --template "{\"version\":\"v2\",\"plugins\":[{\"local\":\"$path\",\"out\":\"$out\",\"opt\":[\"Visibility=Internal\",\"UseAccessLevelOnImports=true\"]}]}"
}

case "${1:-}" in
    generate)
        rm -rf "$3"
        generate_into "$2" "$3"
        ;;
    check)
        "$buf" lint "$2"
        tmp=$(mktemp -d)
        trap 'rm -rf "$tmp"' EXIT
        generate_into "$2" "$tmp"
        if ! diff -r "$tmp" "$3" >/dev/null; then
            echo "error: 生成したコードが.protoと合っていません。make protoで生成し直してcommitしてください" >&2
            exit 1
        fi
        ;;
    *)
        echo "使い方: $0 generate|check <.protoのフォルダー> <生成先>" >&2
        exit 1
        ;;
esac
