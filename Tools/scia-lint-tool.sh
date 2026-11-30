#!/bin/bash
# Tools/SciaLintの実行ファイル（scia-lint、scia-index-lint）を走らせ、規則のテストを走らせる。
# Debugのビルドはswift-syntaxが遅く、scia-lintでリポジトリ全体を読むと毎回40〜60秒かかる。Releaseなら6〜7秒で済むが、空の状態からのビルドに約160秒かかるので、
# Tools/SciaLintの中身とSwiftの版で決まるキーごとに一度だけビルドし、worktreeどうしで共有する.gitの共通ディレクトリのscia-lint/bin/<キー>/に置いて使い回す。
# 規則のテストは、Tools/SciaLintの中（SciaLintRulesとテストの文字列、版を固定した依存）しか読まないので、同じキーで通っていればscia-lint/tested/<キー>の記録を見て飛ばす。
# macOSのbash 3.2は$(...)の中でset -eを効かせないので、関数は結果を変数に入れ、$(...)で呼ばない。
# 使い方:
#   Tools/scia-lint-tool.sh run <scia-lint|scia-index-lint> <引数>...
#   Tools/scia-lint-tool.sh test
set -euo pipefail

# 置き場に残す実行ファイルの組の数。1組は34MBほどで、Tools/SciaLintを変えるたびに増えるので、使った日時の新しいものから残す
KEEP=5

common=$(git rev-parse --path-format=absolute --git-common-dir)/scia-lint

# 作業ツリーのTools/SciaLintの中身（まだcommitしていない変更も含む）と、ビルドに使うSwiftの版で決まるキーをkeyに入れる
compute_key() {
    local tree folder version
    tree=$(Tools/check-stamp.sh tree)
    folder=$(git rev-parse "$tree:Tools/SciaLint")
    version=$(swift --version 2>/dev/null)
    key=$(printf '%s\n%s\n' "$folder" "$version" | shasum -a 256 | cut -c1-16)
}

# ビルドやテストの途中でTools/SciaLintが変わっていたら、その結果を始めたときのキーで残さない
key_unchanged() {
    local started=$key
    compute_key
    [ "$key" = "$started" ]
}

# 組を選んでtouchするまでと、組を置いて古い組を消すまでを、worktreeどうしで排他にする。
# 選んだ組は、touchで使った日時がいちばん新しくなるので、ロックを外したあとの片付けでは消えない。ビルドはロックの外で行い、ほかのworktreeのlintを待たせない
lock() {
    exec 8> "$common/bin.lock"
    lockf -s 8
}

unlock() {
    exec 8>&-
}

# 置き場の実行ファイルの組のフォルダーをdirに入れる。なければReleaseでビルドして置く
find_binaries() {
    local tmp old stale
    dir=$common/bin/$key
    mkdir -p "$common/bin"
    lock
    if [ -d "$dir" ]; then
        touch "$dir"
        unlock
        return
    fi
    unlock
    echo "Tools/SciaLintの中身かSwiftの版が変わったので、SciaLintをReleaseでビルドします" >&2
    swift build --package-path Tools/SciaLint -c release --quiet >&2
    if ! key_unchanged; then
        echo "error: ビルドの途中でTools/SciaLintが変わりました。もう一度走らせてください" >&2
        exit 1
    fi
    tmp=$(mktemp -d "$common/bin/tmp.XXXXXX")
    cp Tools/SciaLint/.build/release/scia-lint Tools/SciaLint/.build/release/scia-index-lint "$tmp/"
    lock
    # ほかのworktreeが同じキーで先に置いていたら、そちらを使う
    [ -d "$dir" ] || mv "$tmp" "$dir"
    rm -rf "$tmp"
    touch "$dir"
    old=$(ls -td "$common"/bin/*/ | grep -v '/tmp\.' | tail -n +$((KEEP + 1)) || true)
    while read -r stale; do
        [ -z "$stale" ] || rm -rf "$stale"
    done <<< "$old"
    unlock
}

case "${1:-}" in
    run)
        name=$2
        shift 2
        compute_key
        find_binaries
        exec "$dir/$name" "$@"
        ;;
    test)
        compute_key
        if [ -e "$common/tested/$key" ]; then
            echo "Tools/SciaLintの中身とSwiftの版が前に規則のテストを通したときと同じなので、飛ばします"
            exit 0
        fi
        swift test --package-path Tools/SciaLint --quiet
        if key_unchanged; then
            mkdir -p "$common/tested"
            touch "$common/tested/$key"
        fi
        ;;
    *)
        echo "使い方: Tools/scia-lint-tool.sh run <scia-lint|scia-index-lint> <引数>... | test" >&2
        exit 1
        ;;
esac
