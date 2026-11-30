#!/usr/bin/env python3
"""設定の保存の形を、mainと比べて互換を壊していないか調べる（docs/settings-storage.md）。

bufのFILEの規則が通す、既存のoneofに候補を足す変更と、設定のキーの一覧（Packages/SciaCore/Tests/SciaCoreTests/Fixtures/setting-keys.json）から
キー、種類、選べる値を消す変更を落とす。bufの検査はTools/check-settings-compat.shが走らせる。

使い方: check-settings-compat.py <mainのProtoのフォルダー> <今のProtoのフォルダー> <mainのキーの一覧> <今のキーの一覧>
       mainのキーの一覧がなければ、キーは比べない
       check-settings-compat.py --self-test
"""
import json
import pathlib
import re
import sys
import tempfile

# 新しい種類を新しいキーのためだけに足す決まりで、候補を足してよいoneof。
OPEN_ONEOFS = {"scia.settings.v1.Value.kind"}


def oneofs(text, package=""):
    """`パッケージ.メッセージ.oneof`ごとの、候補のフィールドの名前。"""
    result = {}
    stack = []
    for raw in text.splitlines():
        line = raw.split("//", 1)[0].strip()
        if not line:
            continue
        match = re.match(r"package\s+([\w.]+)\s*;", line)
        if match:
            package = match.group(1)
            continue
        match = re.match(r"(message|oneof|enum)\s+(\w+)\s*\{", line)
        if match:
            stack.append((match.group(1), match.group(2)))
            if match.group(1) == "oneof":
                result[".".join([package] + [name for _, name in stack])] = set()
            continue
        if line.startswith("}"):
            stack.pop()
            continue
        if stack and stack[-1][0] == "oneof":
            field = re.match(r"[\w.]+\s+(\w+)\s*=", line)
            if field:
                result[".".join([package] + [name for _, name in stack])].add(field.group(1))
    return result


def proto_oneofs(folder):
    result = {}
    for path in sorted(pathlib.Path(folder).rglob("*.proto")):
        result.update(oneofs(path.read_text()))
    return result


def compare_oneofs(main, current):
    errors = []
    for name, members in main.items():
        if name in OPEN_ONEOFS or name not in current:
            continue
        added = current[name] - members
        if added:
            errors.append(f"既存のoneof {name} に候補を足している: {', '.join(sorted(added))}")
    return errors


def compare_keys(main, current):
    errors = []
    for key, spec in main.items():
        now = current.get(key)
        if now is None:
            errors.append(f"設定のキー {key} を消している")
            continue
        lost = set(spec["kinds"]) - set(now["kinds"])
        if lost:
            errors.append(f"設定のキー {key} の種類 {', '.join(sorted(lost))} を消している")
        if "values" in spec:
            if "values" not in now:
                continue
            removed = set(spec["values"]) - set(now["values"])
            if removed:
                errors.append(f"設定のキー {key} の選べる値 {', '.join(sorted(removed))} を消している")
        elif "values" in now:
            errors.append(f"設定のキー {key} の選べる値を、自由な値から限っている")
    return errors


def check(main_folder, current_folder, main_keys, current_keys):
    errors = compare_oneofs(proto_oneofs(main_folder), proto_oneofs(current_folder))
    if pathlib.Path(main_keys).exists():
        errors += compare_keys(json.loads(pathlib.Path(main_keys).read_text()), json.loads(pathlib.Path(current_keys).read_text()))
    return errors


def self_test():
    proto = "package scia.settings.v1;\nmessage M {\n  oneof k {\n    bool x = 1;\n  }\n}\nmessage Value {\n  oneof kind {\n    bool b = 1;\n  }\n}\n"
    grown = proto.replace("bool x = 1;", "bool x = 1;\n    string y = 2;").replace("bool b = 1;", "bool b = 1;\n    string t = 2;")
    assert oneofs(proto) == {"scia.settings.v1.M.k": {"x"}, "scia.settings.v1.Value.kind": {"b"}}
    assert compare_oneofs(oneofs(proto), oneofs(grown)) == ["既存のoneof scia.settings.v1.M.k に候補を足している: y"]
    assert compare_oneofs(oneofs(proto), oneofs(proto + "message N {\n  oneof z {\n    bool q = 1;\n  }\n}\n")) == []
    main = {"a": {"kinds": ["text"], "values": ["x", "y"]}, "b": {"kinds": ["bool", "none"]}, "c": {"kinds": ["text"]}}
    assert compare_keys(main, main) == []
    assert compare_keys(main, {**main, "d": {"kinds": ["number"]}, "a": {"kinds": ["text"], "values": ["x", "y", "z"]}}) == []
    assert compare_keys(main, {"b": main["b"], "c": main["c"]}) == ["設定のキー a を消している"]
    assert compare_keys(main, {**main, "a": {"kinds": ["text"], "values": ["x"]}}) == ["設定のキー a の選べる値 y を消している"]
    assert compare_keys(main, {**main, "b": {"kinds": ["bool"]}}) == ["設定のキー b の種類 none を消している"]
    assert compare_keys(main, {**main, "c": {"kinds": ["text"], "values": ["x"]}}) == ["設定のキー c の選べる値を、自由な値から限っている"]
    with tempfile.TemporaryDirectory() as folder:
        pathlib.Path(folder, "a.proto").write_text(proto)
        assert check(folder, folder, pathlib.Path(folder, "none.json"), pathlib.Path(folder, "none.json")) == []
    print("ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
        sys.exit(0)
    if len(sys.argv) != 5:
        print(__doc__, file=sys.stderr)
        sys.exit(1)
    problems = check(*sys.argv[1:5])
    for problem in problems:
        print(f"error: {problem}", file=sys.stderr)
    sys.exit(1 if problems else 0)
