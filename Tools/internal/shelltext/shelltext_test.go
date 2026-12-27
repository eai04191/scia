package shelltext

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

// describe は、コマンドを「場所: 環境変数 | 名前 引数」の形にする。
func describe(commands []Command) []string {
	var result []string
	for _, c := range commands {
		text := strings.Join(c.Words, " ")
		if len(c.Environment) > 0 {
			text = strings.Join(c.Environment, " ") + " | " + text
		}
		if c.Directory != "/work" {
			text = c.Directory + ": " + text
		}
		result = append(result, text)
	}
	return result
}

func TestCommands(t *testing.T) {
	for text, want := range map[string][]string{
		`a b && c; d | e || f & g`:              {"a b", "c", "d", "e", "f", "g"},
		"a # b; c\nd":                           {"a", "d"},
		`a x#y $# '#z' && b`:                    {"a x#y $# #z", "b"},
		"a \\\n  b\nc":                          {"a b", "c"},
		`A=1 B="2 3" a`:                         {"A=1 B=2 3 | a"},
		`grep 'swift test' docs`:                {"grep swift test docs"},
		`echo "a; b" 'c && d' e\ f`:             {"echo a; b c && d e f"},
		`echo $'it\'s; b' && c`:                 {"echo it's; b", "c"},
		`echo "$(a "b c")" $(d) && e`:           {"a b c", "d", `echo $(a "b c") $(d)`, "e"},
		"echo `a b` \"`c`\"":                    {"a b", "c", "echo `a b` `c`"},
		`echo $((1 + 2)) ${x:-y}; (( i++ )); a`: {"echo $((1 + 2)) ${x:-y}", "a"},
		`a > b 2>&1 < c &> d >> e 3`:            {"a 3"},
		`a 2 > b`:                               {"a 2"},
		`diff <(a b) <(c)`:                      {"a b", "c", "diff /dev/fd /dev/fd"},
		`if a; then b; elif c; then d; else e; fi; while f; do g; done; ! h; { i; }`: {"a", "b", "c", "d", "e", "fi", "f", "g", "done", "h", "i", "}"},
		`case $x in a) b ;; *) c ;; esac`:                                            {"case $x in a", "b", "*", "c", "esac"},
		`x=(a b); y=(c); d`:                                                          {"d"},
		`(cd sub && a); b`:                                                           {"/work/sub: a", "b"},
		`cd sub && a && cd /top; b $(c)`:                                             {"/work/sub: a", "/top: c", "/top: b $(c)"},

		`env -i -u B A=1 a b`:                      {"A=1 | a b"},
		`env -u B A=1 a`:                           {"A=1 | a"},
		`nice -n 10 a b; nice -n10 a; nice a`:      {"a b", "a", "a"},
		`timeout -s KILL 10 a; time -p b; nohup c`: {"a", "b", "c"},
		`find . | xargs -I {} -n 1 a {}; exec b`:   {"find .", "a {}", "b"},
		`sudo -u x a; arch -arm64 b; command -p c`: {"a", "b", "c"},
		`caffeinate -i -t 5 a`:                     {"a"},

		`sh -c 'a b; c'`:                      {"a b", "c"},
		`bash -lc "a 'b c'"`:                  {"a b c"},
		`zsh -l -c 'cd sub; a'; b`:            {"/work/sub: a", "b"},
		`bash -euo pipefail -c 'a'`:           {"a"},
		`eval "a b" c`:                        {"a b c"},
		`bash script.sh -c a`:                 nil,
		`bash <<< 'a b'`:                      {"a b"},
		`ssh host 'a b'`:                      {"ssh host a b"},
		"cat <<EOF > x\na; it's $(b)\nEOF\nc": {"b", "cat", "c"},
		"cat <<'EOF'\na $(b)\nEOF\nc":         {"cat", "c"},
		"cat <<-EOF\n\ta\n\tEOF\nb":           {"cat", "b"},
		"bash <<'EOF' && d\na\nb c\nEOF\ne":   {"a", "b c", "d", "e"},
		"bash -s x <<EOF\na\nEOF":             {"a"},
		"a <<X b <<Y\n1\nX\n2\nY\nc":          {"a b", "c"},
		"x=$(cat <<EOF\na )\nEOF\n); b":       {"cat", "b"},
		`a 'unfinished`:                       {"a unfinished"},
		`a "unfinished $(b`:                   {"b", "a unfinished $(b"},
		"":                                    nil,
	} {
		if got := describe(Commands(text, "/work")); !slices.Equal(got, want) {
			t.Errorf("%s\n got %q\nwant %q", text, got, want)
		}
	}
}

func TestCommandsThatDoNotInheritThePath(t *testing.T) {
	for text, want := range map[string]bool{
		`a`:                          false,
		`X=1 a`:                      false,
		`PATH=/usr/bin a`:            true,
		`env X=1 a`:                  false,
		`env -i X=1 a`:               true,
		`env - a`:                    true,
		`env -iu X a`:                true,
		`env --ignore-environment a`: true,
		`sudo a`:                     true,
		`sh -c 'a'`:                  false,
		`zsh -lc 'a'`:                true,
		`bash --login -c 'a'`:        true,
		`zsh -l -c 'sh -c a'`:        true,
		`nice -n 1 a`:                false,
		`PATH=/nowhere:$PATH a`:      false,
		`PATH="/usr/bin:$PATH" a`:    true,
		`(export PATH=/bin; a)`:      true,
		`sh -c 'PATH=/bin; a'`:       true,
	} {
		got := slices.DeleteFunc(Commands(text+"; b", ""), func(c Command) bool { return c.Words[0] == "export" })
		if len(got) != 2 || got[0].Words[0] != "a" || got[0].OwnPath != want || got[1].OwnPath {
			t.Errorf("%s: %+v", text, got)
		}
	}
	for text, want := range map[string]bool{
		`PATH=/bin:/usr/bin`:                  true,
		`export X=1 PATH=/usr/bin`:            true,
		`export PATH=/opt/homebrew/lib:$PATH`: false,
		`export PATH="${PATH}:/usr/bin"`:      false,
		`x=1`:                                 false,
	} {
		got := Commands(text+" && a", "")
		if last := got[len(got)-1]; last.Words[0] != "a" || last.OwnPath != want {
			t.Errorf("%s: %+v", text, got)
		}
	}
}

func TestScriptFiles(t *testing.T) {
	dir := t.TempDir()
	for name, text := range map[string]string{
		"build.sh":      "cd sub\na\n. ../more\n",
		"more":          "b\n",
		"run":           "#!/usr/bin/env zsh\nc\n",
		"program.py":    "#!/usr/bin/env python3\nd\n",
		"loop.sh":       "e\nbash loop.sh\n",
		"sub/ignored":   "",
		"with space.sh": "f\n",
	} {
		path := filepath.Join(dir, name)
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(text), 0755); err != nil {
			t.Fatal(err)
		}
	}
	names := func(commands []Command) string {
		var result []string
		for _, c := range commands {
			result = append(result, strings.Join(c.Words, " "))
		}
		return strings.Join(result, ",")
	}
	for text, want := range map[string]string{
		"bash build.sh; z":     "a,b,z",
		"zsh -l build.sh":      "a,b",
		"./run && z":           "./run,c,z",
		"cd sub && ../run":     "../run,c",
		"./program.py":         "./program.py",
		"bash loop.sh":         "e,e,e,e,e",
		"bash < build.sh":      "a,b",
		"bash 'with space.sh'": "f",
		"bash missing.sh; z":   "z",
	} {
		if got := names(CommandsWithScripts(text, dir)); got != want {
			t.Errorf("%s: %s, want %s", text, got, want)
		}
	}
	if got := names(Commands("bash build.sh; ./run", dir)); got != "./run" {
		t.Errorf("read a script: %s", got)
	}
	if got := CommandsWithScripts("bash build.sh", dir); got[0].Script != filepath.Join(dir, "build.sh") || got[0].Directory != filepath.Join(dir, "sub") {
		t.Errorf("%+v", got[0])
	}
}
