package buildsteps

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestScheduledPushPublishesFromPushedCommit(t *testing.T) {
	tools, err := filepath.Abs("../..")
	if err != nil {
		t.Fatal(err)
	}
	repo, origin, bin := t.TempDir(), t.TempDir(), t.TempDir()
	t.Chdir(repo)
	t.Setenv("GIT_CONFIG_GLOBAL", os.DevNull)
	t.Setenv("GIT_CONFIG_NOSYSTEM", "1")
	t.Setenv("GIT_ALLOW_PROTOCOL", "file")
	t.Setenv("PATH", bin+":"+os.Getenv("PATH"))
	t.Setenv("CODEX_API_KEY", "not-for-local-generation")
	t.Setenv("OPENAI_API_KEY", "not-for-local-generation")
	t.Setenv("ORIGIN", origin)
	saved := filepath.Join(t.TempDir(), "notes.json")
	t.Setenv("SAVED", saved)
	runGit := func(args ...string) string {
		t.Helper()
		out, err := git(args...)
		if err != nil {
			t.Fatal(args, err)
		}
		return out
	}
	put := func(path, content string) {
		t.Helper()
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(content), 0755); err != nil {
			t.Fatal(err)
		}
	}
	runGit("init", "--bare", "-b", "main", origin)
	runGit("init", "-b", "main")
	runGit("remote", "add", "origin", origin)
	runGit("config", "user.email", "test@example.org")
	runGit("config", "user.name", "Test")
	for _, dir := range []string{"cmd/what-to-test", "internal/tool", "internal/whattotest"} {
		if err := os.CopyFS(filepath.Join("Tools", dir), os.DirFS(filepath.Join(tools, dir))); err != nil {
			t.Fatal(err)
		}
	}
	for _, name := range []string{"run", "go.mod", "go.sum"} {
		raw, err := os.ReadFile(filepath.Join(tools, name))
		if err != nil {
			t.Fatal(err)
		}
		put(filepath.Join("Tools", name), string(raw))
	}
	put("App/Screen.swift", "before")
	put("Tools/TestFlightSettings/Package.swift", "package")
	put("Packages/SciaCore/setting", "committed")
	runGit("add", ".")
	runGit("commit", "-m", "base")
	base := runGit("rev-parse", "HEAD")
	t.Setenv("BASE", base)
	put("App/Screen.swift", "after")
	runGit("commit", "-am", "head")
	head := runGit("rev-parse", "HEAD")
	t.Setenv("HEAD_SHA", head)
	put("Tools/run", "#!/bin/sh\nexit 99\n")
	put("Packages/SciaCore/setting", "dirty")
	put("App/Screen.swift", "dirty")

	put(filepath.Join(bin, "gh"), `#!/bin/sh
set -eu
test "$(git --git-dir="$ORIGIN" rev-parse refs/heads/main)" = "$HEAD_SHA"
case "$1 $2" in
  "run list") echo "$BASE";;
  "variable list") if test -f "$SAVED"; then cat "$SAVED"; fi;;
  "variable set") test "$3" = TESTFLIGHT_NOTES; cat > "$SAVED";;
  *) exit 1;;
esac
`)
	put(filepath.Join(bin, "swift"), `#!/bin/sh
set -eu
cat "$3/../../Packages/SciaCore/setting"
`)
	put(filepath.Join(bin, "codex"), `#!/bin/sh
set -eu
test -z "${CODEX_API_KEY-}${OPENAI_API_KEY-}"
test "$(cat settings-paths.txt)" = committed
test "$(cat before/App/Screen.swift)" = before
test "$(cat after/App/Screen.swift)" = after
test -s changes.diff
test -n "$(cat)"
while test "$#" -gt 0; do
  case "$1" in
    --ignore-user-config|*forced_login_method=*|*model_provider=*)
      echo "Codex provider overridden: $1" >&2
      exit 1;;
    --model) model=$2; shift;;
    --output-last-message) output=$2; shift;;
  esac
  shift
done
test "$model" = gpt-6.2-sol
echo "$RESULT" > "$output"
`)
	run := func(wantSuccess bool) {
		t.Helper()
		out, err := exec.Command("/bin/bash", "-c", pushAndPublish, "scheduled-push", "git").CombinedOutput()
		if (err == nil) != wantSuccess {
			t.Fatalf("scheduled push: %v\n%s", err, out)
		}
	}
	t.Setenv("RESULT", `{"features":[],"fixes":[""]}`)
	run(false)
	if _, err := os.Stat(saved); !os.IsNotExist(err) || runGit("--git-dir="+origin, "rev-parse", "main") != head {
		t.Fatal("generation failure must leave main pushed and the variable unset")
	}

	// 前回のpushが済んでいても、ノートがなければ作る。
	t.Setenv("RESULT", `{"features":[],"fixes":["更新"]}`)
	run(true)
	raw, err := os.ReadFile(saved)
	var got struct {
		Base, Head string
		Fixes      []string
	}
	if err != nil || json.Unmarshal(raw, &got) != nil || got.Base != base || got.Head != head || strings.Join(got.Fixes, "") != "更新" {
		t.Fatalf("saved %s, %v", raw, err)
	}
	t.Setenv("RESULT", "invalid")
	run(true)
	t.Setenv("BASE", head)
	run(true)
	t.Setenv("BASE", "")
	run(true)
}
