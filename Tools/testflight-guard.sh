#!/bin/bash
# TestFlightに出すビルドを、ローカルのmainの先端で、作業ツリーに変更がないものに限る（docs/settings-storage.md）。
# mainは確認を通った変更でしか進まず、設定の保存の形もmainと比べて互換を確かめているので、ほかのcommitから出すと、その保証が外れる。
# GitHub Actionsは、発火したcommitをmainとしてcheckoutしてから走らせる（.github/workflows/testflight.yml）。
set -euo pipefail

if ! main=$(git rev-parse --verify --quiet refs/heads/main); then
    echo "error: ローカルのmainがないので、TestFlightに出せません" >&2
    exit 1
fi
if [[ "$(git rev-parse HEAD)" != "$main" ]]; then
    echo "error: TestFlightにはmainの先端だけを出します。HEADがmainの先端ではありません" >&2
    exit 1
fi
if [[ -n "$(git status --porcelain)" ]]; then
    echo "error: TestFlightにはcommitした中身だけを出します。作業ツリーに変更があります" >&2
    exit 1
fi
