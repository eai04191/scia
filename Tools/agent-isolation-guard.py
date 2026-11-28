#!/usr/bin/env python3
"""書き込めるsubagentを、親と同じworktreeで起動するのを、実行の前に止める。Claude CodeのPreToolUseのhookから呼ぶ。

並行して作業するスレッドはworktreeも分ける（AGENTS.mdの「シミュレーター」）。同じworktreeで書くと、make build・make testの成果物と、
worktree単位のシミュレーターの貸し借りを取り合い、同じブランチへのcommitがぶつかるため。
`isolation: "worktree"`を付けずに起動したら止める。書き込むツール（Edit、Write、Bash）を持たないsubagent（WITHOUT_WRITE）だけは止めない。
Explore、Planは読むためのsubagentだが、Bashを持ち、ファイルを書き換えたりビルドを走らせたりできるので止める。

標準入力にhookの入力のJSONを受け取り、止めるときは理由を標準エラーに書いて終了コード2で終わる。
"""

import json
import sys

WITHOUT_WRITE = {
    "web-fetch",
    "feature-dev:code-explorer",
    "feature-dev:code-architect",
    "feature-dev:code-reviewer",
}


def main() -> int:
    data = json.load(sys.stdin)
    if data.get("tool_name") != "Agent":
        return 0
    tool_input = data.get("tool_input") or {}
    # 省くとgeneral-purposeになる。
    kind = tool_input.get("subagent_type") or "general-purpose"
    if kind in WITHOUT_WRITE or tool_input.get("isolation") in ("worktree", "remote"):
        return 0
    print(
        f"subagent（{kind}）を、親と同じworktreeで起動しようとしている。書き込めるsubagentは`isolation: \"worktree\"`を付けて別のworktreeで動かす（AGENTS.mdの「並行して作業するスレッドは、worktreeも分ける」）。",
        file=sys.stderr,
    )
    return 2


if __name__ == "__main__":
    sys.exit(main())
