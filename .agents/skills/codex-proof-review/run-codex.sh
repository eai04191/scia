#!/bin/bash
# 使い捨ての複製の中でCodexのレビューを走らせる。コマンドからは、複製への書き込みとテストの実行、外への通信はできるが、ホームの資格情報とKeychainと環境変数の秘密は読めない。
# 複製の中で呼んだswiftのビルドとテストは、別のMacの、同じように狭めたsandboxの中で走る。
# 使い方: run-codex.sh <複製> <指示のファイル> <stdoutの保存先> <stderrの保存先>
set -euo pipefail

copy="${1:?複製を渡す}"
prompt="${2:?指示のファイルを渡す}"
out="${3:?stdoutの保存先を渡す}"
log="${4:?stderrの保存先を渡す}"

root="$(cd "$(dirname "$0")/../../.." && pwd)"
work="$(mktemp -d)"
serving=""
cleanup() {
    if [ -n "$serving" ]; then
        kill "$serving" 2>/dev/null || true
        wait "$serving" || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT
: >"$log"

# sandboxの外で、中からの依頼を待つ。別のMacにつなぐSSHの秘密鍵は、sandboxの中から読めない。
"$root/Tools/run" test-dispatch serve "$copy" "$work" 2>>"$log" &
serving=$!
until [ -S "$work/dispatch.sock" ]; do
    if ! kill -0 "$serving" 2>/dev/null; then
        echo "error: 別のMacに頼む処理を起動できません: $log" >&2
        exit 1
    fi
    sleep 0.1
done

# Codexは自分自身をsandboxの中で起動する。本体はホームの中にあり、ホームを読めないと起動できないので、外へコピーする。
codex_binary="$(realpath "$(command -v codex)")"
release="$(dirname "$(dirname "$codex_binary")")"
cp -cR "$release" "$work/codex-release"

mkdir "$work/home"
# ログインシェルは/etc/zprofileなどでPATHを並べ直すので、そのあとに読まれるファイルでも先頭に置く。
for file in .zshenv .zprofile .bash_profile; do
    echo "export PATH='$work/bin':\"\$PATH\"" >"$work/home/$file"
done
# agentのシェルのPATHの先頭にあるmakeとswift（Tools/run agent-shell）は、sandboxの中では別のMacに届かないので外す。
PATH="$(tr ':' '\n' <<<"$PATH" | grep -v '/scia-agent/bin$' | paste -sd ':' -)"
user_cache="$(getconf DARWIN_USER_CACHE_DIR)"
user_cache="${user_cache%/}"
shared_objects="$(cat "$copy/.git/objects/info/alternates")"

filesystem="\":root\"=\"deny\",\":minimal\"=\"read\",\":tmpdir\"=\"write\",\":slash_tmp\"=\"write\""
filesystem+=",\"$user_cache\"=\"write\",\"$shared_objects\"=\"read\",\"/Applications/Xcode.app\"=\"read\""

(
    cd "$copy"
    "$work/codex-release/bin/codex" review \
        -c "permissions.proof={extends=\":workspace\",filesystem={$filesystem},network={enabled=true}}" \
        -c 'default_permissions="proof"' \
        -c 'shell_environment_policy.inherit="core"' \
        -c "shell_environment_policy.set.HOME=\"$work/home\"" \
        -c 'model="gpt-6.1-sol"' \
        -c 'model_reasoning_effort="high"' \
        -
) <"$prompt" >"$out" 2>>"$log"
