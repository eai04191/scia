#!/usr/bin/env python3
"""画面に関わる作業をしたのに、画像を送らずにターンを終えるのを止める。Claude CodeのStop hookから呼ぶ。

UIの変更や画面の確認の報告には、スクリーンショットか録画を添える。`Tools/sim.sh dump`の文字だけで確かめて、
画像を送らずに報告を終えることが繰り返されたので、思い出せるかに任せずに止める。

ターン（使う人の最後のメッセージから後）のtranscriptを読み、次のどちらかがあるのに画像を送っていなければ止める。

- `App/Sources`の下のファイルを、Edit・Write・MultiEditか、Bashの`sed -i`・`perl -i`で書き換えた。
- `Tools/sim.sh`（`open`、`axe`の操作、`ctl`の`openurl`・`launch`・`ui`・`io`）か、シミュレーターのツールで、端末の画面を動かした。

送ったとみなすのは、`SendUserFile`で画像か動画（IMAGE_SUFFIXES）を渡したとき、本文に画像を`![…](….png)`で埋め込んだとき、
録画を絶対パスで書いたとき（本文に`/…/*.mov`か`/…/*.mp4`があるとき）。録画はSendUserFileで貼らずに元のファイルのパスを書く決まりがあるため。
バックグラウンドの処理の完了の通知で再開した続きは、同じターンとして読む。バックグラウンドの処理（`make test`、subagentなど）の
終わりを待って一度返すときは、続きで報告するので止めない。

画面に出ない変更（ログだけの変更など）や、シミュレーターを使えないときは、最終応答に`画像なし: <理由>`の行（NO_IMAGE_LINE）を
書けば止めない。理由が使う人にそのまま見えるように、止められる前でも後でも、この行がなければ通さない。
ただし、同じターンで2回止めたら3回目は通す。行を書かずに終え続けて、ターンが終わらなくなるのを避けるため。

標準入力にhookの入力のJSONを受け取り、止めるときは`{"decision": "block", "reason": …}`を標準出力に書く。
`--replay <transcript>...`で、過去のtranscriptのターンごとに止めるかを出す。`--self-test`で、ターンの読み方と止める条件を確かめる。
"""

import json
import importlib.util
import os
import re
import shlex
import sys

# コマンドの実行される位置を読む語の決まりは、借りていない端末への命令を止めるhookと揃える。
_spec = importlib.util.spec_from_file_location("sim_lease_guard", os.path.join(os.path.dirname(os.path.abspath(__file__)), "sim-lease-guard.py"))
_sim_lease_guard = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_sim_lease_guard)
WRAPPERS, SHELLS, CONTROL_PREFIXES = _sim_lease_guard.WRAPPERS, _sim_lease_guard.SHELLS, _sim_lease_guard.CONTROL_PREFIXES

MARKER = "画像を添えて報告する"
IMAGE_SUFFIXES = {".png", ".jpg", ".jpeg", ".heic", ".gif", ".mov", ".mp4"}
EDIT_TOOLS = {"Edit", "Write", "MultiEdit"}
SIMULATOR_TOOL = "mcp__Claude_Code_iOS_Simulator__control"
# シミュレーターのツールのうち、画面を動かす操作。screenshot、attachなどは数えない。
SIMULATOR_TOOL_ACTIONS = {
    "launch", "tap", "swipe", "touch_path", "touch2_path", "text", "button", "press_key",
    "set_appearance", "set_keyboard", "open_url", "rotate", "set_posture",
}
# `Tools/sim.sh ctl '<端末>' <操作>`のうち、画面を動かす操作。
CTL_OPERATIONS = {"openurl", "launch", "ui", "io"}
# `Tools/sim.sh axe '<端末>' <操作>`のうち、画面を読むだけの操作。
AXE_READ_ONLY = {"describe-ui", "displays"}
RECORDING_PATH = re.compile(r"/[^\s`'\"()]+\.(?:mov|mp4)\b")
MARKDOWN_IMAGE = re.compile(r"!\[[^\]]*\]\([^)]+\.(?:png|jpe?g|heic|gif)\)", re.IGNORECASE)
# 使う人ではなく、アプリや通知が差し込むメッセージ。前のターンの続きとして読む。
NO_IMAGE_LINE = re.compile(r"^[ \t>*_-]*画像なし[*_]*[:：][*_ \t]*[^\s*_]", re.MULTILINE)
CONTINUATION_PREFIXES = ("<task-notification", "<side-sessions-event", "<ci-monitor-event", "This session is being continued")


def executed_commands(command):
    """コマンドが実行するコマンドの語の並び。`echo Tools/sim.sh open`の引数のような、実行されない語は含めない。
    `bash -c "..."`や`eval`に渡した文字列は、コマンドとして実行されるので中も読む。分けられないコマンドは空を返す。"""
    text = command.replace("\\\n", " ").replace("\n", " ; ")
    try:
        lexer = shlex.shlex(text, posix=True, punctuation_chars=True)
        lexer.whitespace_split = True
        tokens = list(lexer)
    except ValueError:
        return []
    result, segment = [], []
    for token in tokens + [";"]:
        if not re.fullmatch(r"[();<>|&]+", token):
            segment.append(token)
            continue
        words, segment = segment, []
        while words and (words[0] in CONTROL_PREFIXES or re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*", words[0])
                         or os.path.basename(words[0]) in WRAPPERS or (words[0].startswith("-") and len(words) > 1)):
            words = words[1:]
        if not words:
            continue
        name = os.path.basename(words[0])
        if name in SHELLS:
            for index, word in enumerate(words[1:], start=1):
                if re.fullmatch(r"-[a-zA-Z]*c[a-zA-Z]*", word) and index + 1 < len(words):
                    result += executed_commands(words[index + 1])
                    break
        elif name == "eval":
            result += executed_commands(" ".join(words[1:]))
        else:
            result.append(words)
    return result


def operates_simulator(command):
    """Bashのコマンドが`Tools/sim.sh`で端末の画面を動かすか。"""
    for words in executed_commands(command):
        if os.path.basename(words[0]) != "sim.sh" or len(words) < 2:
            continue
        rest = words[1:]
        if rest[0] == "open":
            return True
        if rest[0] == "axe" and len(rest) > 2 and rest[2] not in AXE_READ_ONLY:
            return True
        if rest[0] == "ctl" and len(rest) > 2 and rest[2] in CTL_OPERATIONS:
            return True
    return False


def edits_app_sources(command):
    """Bashのコマンドが`App/Sources`の下のファイルをその場で書き換えるか。"""
    for words in executed_commands(command):
        if os.path.basename(words[0]) not in {"sed", "perl"}:
            continue
        in_place = any(re.fullmatch(r"-[a-zA-Z]*i.*", word) for word in words[1:])
        if in_place and any("App/Sources/" in word for word in words[1:]):
            return True
    return False


def is_app_source(path):
    return "/App/Sources/" in path or path.startswith("App/Sources/")


def text_of(entry):
    content = entry.get("message", {}).get("content")
    if isinstance(content, str):
        return content
    return " ".join(item.get("text", "") for item in content or [] if isinstance(item, dict) and item.get("type") == "text")


def is_turn_start(entry):
    """使う人のメッセージか。ツールの結果、hookの差し込み、バックグラウンドの処理の完了などの通知は数えない。"""
    if entry.get("type") != "user" or entry.get("isMeta") or entry.get("isSidechain") or entry.get("isCompactSummary"):
        return False
    content = entry.get("message", {}).get("content")
    if not isinstance(content, str) and all(isinstance(item, dict) and item.get("type") == "tool_result" for item in content or []):
        return False
    return not text_of(entry).lstrip().startswith(CONTINUATION_PREFIXES)


def read_entries(path):
    entries = []
    with open(path, encoding="utf-8") as file:
        for line in file:
            try:
                entries.append(json.loads(line))
            except json.JSONDecodeError:
                continue
    return entries


def read_last_turn(path, chunk_size=1 << 16):
    """transcriptの末尾から、最後のターンの始まりまでだけを読む。Stopのたびに長いtranscriptの全体を読まないため。"""
    entries, rest = [], b""
    with open(path, "rb") as file:
        position = file.seek(0, os.SEEK_END)
        while True:
            size = min(chunk_size, position)
            position -= size
            file.seek(position)
            lines = (file.read(size) + rest).split(b"\n")
            # 先頭の行は、前のかたまりに続きがあるかもしれないので、次に回す。
            rest = lines.pop(0) if position > 0 else b""
            for line in reversed(lines):
                try:
                    entry = json.loads(line)
                except (json.JSONDecodeError, UnicodeDecodeError):
                    continue
                entries.append(entry)
                if is_turn_start(entry):
                    return list(reversed(entries))
            if position == 0:
                return list(reversed(entries))


def turns(entries):
    """transcriptをターンごとのエントリーの並びに分ける。"""
    result, current = [], []
    for entry in entries:
        if is_turn_start(entry):
            if current:
                result.append(current)
            current = []
        current.append(entry)
    if current:
        result.append(current)
    return result


def tool_uses(turn):
    for name, tool_input, _ in tool_calls(turn):
        yield name, tool_input


def tool_calls(turn):
    for entry in turn:
        if entry.get("type") != "assistant" or entry.get("isSidechain"):
            continue
        for item in entry.get("message", {}).get("content") or []:
            if isinstance(item, dict) and item.get("type") == "tool_use":
                yield item.get("name"), item.get("input") or {}, item.get("id")


def succeeded(turn):
    """結果が返り、失敗（hookに止められた、ファイルがないなど）でなかった呼び出しのid。"""
    ids = set()
    for entry in turn:
        content = entry.get("message", {}).get("content")
        if entry.get("type") != "user" or not isinstance(content, list):
            continue
        for item in content:
            if isinstance(item, dict) and item.get("type") == "tool_result" and not item.get("is_error"):
                ids.add(item.get("tool_use_id"))
    return ids


def assistant_texts(turn):
    for entry in turn:
        if entry.get("type") != "assistant" or entry.get("isSidechain"):
            continue
        for item in entry.get("message", {}).get("content") or []:
            if isinstance(item, dict) and item.get("type") == "text":
                yield item.get("text", "")


def block_count(turn):
    return sum(1 for entry in turn
               if entry.get("type") == "user" and text_of(entry).startswith("Stop hook feedback") and MARKER in text_of(entry))


def background_pending(turn):
    """バックグラウンドで始めた処理（Bashのrun_in_background、subagent）のうち、終わった通知がまだなく、止めてもいないものがあるか。
    あれば、そのあとの通知でターンが続くので、ここでは止めない。"""
    started = {tool_id for name, tool_input, tool_id in tool_calls(turn)
               if name == "Agent" or tool_input.get("run_in_background")} & succeeded(turn)
    if not started:
        return False
    # 通知はユーザーのメッセージかattachmentで届き、`<tool-use-id>`に始めた呼び出しのidを持つ。
    # TaskStopで止めた処理には通知が来ないので、始めたときの結果にある処理のIDで突き合わせる。
    finished, task_ids, stopped = set(), {}, set()
    for entry in turn:
        content = entry.get("message", {}).get("content")
        if entry.get("type") == "assistant":
            for item in content or []:
                if isinstance(item, dict) and item.get("type") == "tool_use" and item.get("name") in ("TaskStop", "KillShell", "KillBash"):
                    tool_input = item.get("input") or {}
                    stopped.add(tool_input.get("task_id") or tool_input.get("shell_id"))
        elif entry.get("type") in ("user", "attachment"):
            text = json.dumps(entry, ensure_ascii=False)
            finished.update(re.findall(r"<tool-use-id>(toolu_\w+)</tool-use-id>", text))
            for item in content if isinstance(content, list) else []:
                if isinstance(item, dict) and item.get("type") == "tool_result" and item.get("tool_use_id") in started:
                    match = re.search(r"with ID: (\w+)", json.dumps(item.get("content"), ensure_ascii=False))
                    if match:
                        task_ids[item["tool_use_id"]] = match.group(1)
    return any(tool_id not in finished and task_ids.get(tool_id) not in stopped for tool_id in started)


def judge(turn, last_message=""):
    """ターンを止める理由。止めなければNone。"""
    if block_count(turn) >= 2:
        return None
    edited, operated, sent = [], False, False
    ok = succeeded(turn)
    for name, tool_input, tool_id in tool_calls(turn):
        if name in EDIT_TOOLS and is_app_source(tool_input.get("file_path", "")):
            edited.append(tool_input["file_path"])
        elif name == "Bash":
            command = tool_input.get("command", "")
            if "App/Sources/" in command and edits_app_sources(command):
                edited.append("App/Sources（Bashで書き換え）")
            if "sim.sh" in command and operates_simulator(command):
                operated = True
        elif name == SIMULATOR_TOOL and tool_input.get("action") in SIMULATOR_TOOL_ACTIONS:
            operated = True
        elif name == "SendUserFile" and tool_id in ok:
            if any(os.path.splitext(str(path))[1].lower() in IMAGE_SUFFIXES for path in tool_input.get("files") or []):
                sent = True
    if not (edited or operated) or sent:
        return None
    if any(RECORDING_PATH.search(text) or MARKDOWN_IMAGE.search(text) for text in [last_message, *assistant_texts(turn)]):
        return None
    final = last_message or next(reversed(list(assistant_texts(turn))), "")
    if NO_IMAGE_LINE.search(final):
        return None
    if background_pending(turn):
        return None
    done = "App/Sourcesの画面のコードを変えた" if edited else "シミュレーターで画面を操作した"
    return (f"このターンで{done}のに、ユーザーに画像を送っていない。{MARKER}。"
            "シミュレーターで変えた画面を撮り（Tools/sim.sh shot '<借りた端末>' --full <ファイル>）、原寸のPNGをSendUserFileで送ってから、"
            "報告を書き直す。動きのある変更は録画の絶対パスも書く。画面に出ない変更だった、"
            "シミュレーターを使えなかったなど、送れない・送る意味がないときは、報告に「画像なし: <理由>」の行を書いて終える。")


def main():
    payload = json.load(sys.stdin)
    path = payload.get("transcript_path")
    if not path or not os.path.exists(path):
        return 0
    turn = read_last_turn(path)
    if not turn:
        return 0
    reason = judge(turn, payload.get("last_assistant_message") or "")
    if reason:
        print(json.dumps({"decision": "block", "reason": reason}, ensure_ascii=False))
    return 0


def replay(paths):
    """過去のtranscriptのターンごとに、止めるかを1行ずつ出す（止める/通す、ファイル、ターンの先頭の行の時刻、使う人のメッセージの冒頭）。"""
    for path in paths:
        for turn in turns(read_entries(path)):
            first = turn[0]
            text = text_of(first)
            verdict = "止める" if judge(turn) else "通す"
            print("\t".join([verdict, path, first.get("timestamp", ""), re.sub(r"\s+", " ", text)[:80]]))
    return 0


def self_test():
    def user(text, **extra):
        return {"type": "user", "message": {"content": text}, **extra}

    def tool(name, tool_input, tool_id="toolu_x"):
        return {"type": "assistant", "message": {"content": [{"type": "tool_use", "id": tool_id, "name": name, "input": tool_input}]}}

    def said(text):
        return {"type": "assistant", "message": {"content": [{"type": "text", "text": text}]}}

    def result(tool_id, text, is_error=False):
        return {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": tool_id, "content": text, "is_error": is_error}]}}

    edit = tool("Edit", {"file_path": "/w/App/Sources/Settings/SettingsView.swift"})
    tap = tool("Bash", {"command": "Tools/sim.sh axe 'Scia 1' tap -x 10 -y 20 >/dev/null; Tools/sim.sh dump 'Scia 1'"})
    sent = [tool("SendUserFile", {"files": ["/tmp/a/shot.png"]}, "toolu_send"), result("toolu_send", "sent")]
    failed_send = [tool("SendUserFile", {"files": ["/tmp/a/none.png"]}, "toolu_send"), result("toolu_send", "no such file", True)]
    background = tool("Bash", {"command": "make check-test", "run_in_background": True}, "toolu_bg")
    refused_agent = [tool("Agent", {"prompt": "x"}, "toolu_agent"), result("toolu_agent", "hookに止められた", True)]
    cases = {
        "画面のコードを変えて画像を送らない": ([user("直して"), edit, said("直しました")], True),
        "画面のコードを変えて画像を送った": ([user("直して"), edit, *sent, said("直しました")], False),
        "端末を操作して文字だけで答える": ([user("当たり判定は？"), tap, said("右半分です")], True),
        "端末を読むだけ": ([user("今の画面は？"), tool("Bash", {"command": "Tools/sim.sh dump 'Scia 1'"}), said("設定です")], False),
        "ctlでURLを開く": ([user("見て"), tool("Bash", {"command": "Tools/sim.sh ctl 'Scia 1' openurl 'scia://settings'"}), said("開きました")], True),
        "ctlで入れるだけ": ([user("入れて"), tool("Bash", {"command": "Tools/sim.sh ctl 'Scia 1' install X.app"}), said("入れました")], False),
        "シミュレーターのツールでタップ": ([user("タップして"), tool(SIMULATOR_TOOL, {"action": "tap"}), said("タップしました")], True),
        "シミュレーターのツールで撮るだけ": ([user("見て"), tool(SIMULATOR_TOOL, {"action": "screenshot"}), said("見ました")], False),
        "docsだけを変える": ([user("書いて"), tool("Edit", {"file_path": "/w/docs/vision.md"}), said("書きました")], False),
        "コードを変えずに答える": ([user("なぜ？"), said("理由は")], False),
        "sedでその場で書き換える": ([user("直して"), tool("Bash", {"command": "sed -i '' 's/a/b/' App/Sources/A.swift"}), said("直しました")], True),
        "App/Sourcesをgrepするだけ": ([user("探して"), tool("Bash", {"command": "grep -rn foo App/Sources | sed -n 1,3p"}), said("ありました")], False),
        "録画を絶対パスで書く": ([user("直して"), edit, said("録画: /tmp/a/record.mov")], False),
        "画像を本文に埋め込む": ([user("直して"), edit, said("![設定](/tmp/a/shot.png)")], False),
        "前のターンの操作は数えない": ([user("タップして"), tap, *sent, said("タップしました"), user("なぜ？"), said("理由は")], False),
        "画像なしの理由を書く": ([user("直して"), edit, said("直しました。\n\n画像なし: ログを足しただけで、画面は変わらない")], False),
        "太字の画像なしの理由を書く": ([user("直して"), edit, said("直しました。\n- **画像なし**: 画面は変わらない")], False),
        "理由のない画像なし": ([user("直して"), edit, said("直しました。\n画像なし:")], True),
        "理由が次の段落にある画像なし": ([user("直して"), edit, said("直しました。\n画像なし:   \n\nテストは通りました。")], True),
        "太字だけの画像なし": ([user("直して"), edit, said("直しました。\n**画像なし:**")], True),
        "途中の応答の画像なしは数えない": ([user("直して"), said("画像なし: まだ"), edit, said("直しました")], True),
        "止めたあとも理由がなければ止める": ([user("直して"), edit, said("直しました"),
                                    user(f"Stop hook feedback:\n{MARKER}", isMeta=True), said("ログだけの変更です")], True),
        "2回止めたら通す": ([user("直して"), edit, said("直しました"), user(f"Stop hook feedback:\n{MARKER}", isMeta=True), said("a"),
                          user(f"Stop hook feedback:\n{MARKER}", isMeta=True), said("b")], False),
        "バックグラウンドの処理を待つ": ([user("直して"), edit, background, result("toolu_bg", "running with ID: b1"), said("待ちます")], False),
        "通知で再開した続きも同じターン": ([user("直して"), edit, background, result("toolu_bg", "running with ID: b1"), said("待ちます"),
                                  user("<task-notification>\n<tool-use-id>toolu_bg</tool-use-id>\n</task-notification>"), said("通りました")], True),
        "画像を送るのに失敗した": ([user("直して"), edit, *failed_send, said("直しました")], True),
        "起動を止められたsubagentは待たない": ([user("直して"), edit, *refused_agent, said("直しました")], True),
        "sim.shを表示するだけ": ([user("使い方は？"), tool("Bash", {"command": "echo Tools/sim.sh open 'Scia 1' scia://settings"}), said("こうです")], False),
        "シェルに渡してsim.shで開く": ([user("見て"), tool("Bash", {"command": "bash -lc \"Tools/sim.sh open 'Scia 1' scia://settings\""}), said("開きました")], True),
        "止めた処理は待たない": ([user("直して"), edit, background, result("toolu_bg", "running with ID: b1"),
                              tool("TaskStop", {"task_id": "b1"}), said("止めました")], True),
    }
    failed = False
    for name, (entries, expected) in cases.items():
        actual = judge(turns(entries)[-1]) is not None
        if actual != expected:
            failed = True
            print(f"NG: {name}\n  期待: {'止める' if expected else '通す'}\n  実際: {'止める' if actual else '通す'}")
    print("self-test " + ("失敗" if failed else "OK"))
    return 1 if failed else 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    sys.exit(replay(sys.argv[2:]) if sys.argv[1:2] == ["--replay"] else main())
