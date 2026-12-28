package agentshell

import (
	"bytes"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/commandtest"
	"scia.tools/internal/testdispatch"
	"strings"
	"testing"
)

func TestSessionGetsTheCommandsOfMain(t *testing.T) {
	commandtest.OpenSources(t)
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	root, environment, binary := filepath.Join(dir, "root"), filepath.Join(dir, "environment"), filepath.Join(dir, "agent-shell")
	execute := func(name string, args ...string) string {
		t.Helper()
		cmd := exec.Command(name, args...)
		cmd.Dir = root
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("%s %v: %v: %s", name, args, err, out)
		}
		return strings.TrimSpace(string(out))
	}
	if err := os.MkdirAll(filepath.Join(root, "Tools"), 0755); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"go.mod", "go.sum", "cmd", "internal"} {
		execute("cp", "-R", tools(t, name), filepath.Join(root, "Tools", name))
	}
	execute("go", "build", "-C", tools(t, ""), "-o", binary, "./cmd/agent-shell")
	execute("git", "init", "-q", "-b", "main")
	execute("git", "add", ".")
	execute("git", "-c", "user.name=x", "-c", "user.email=x@example.invalid", "commit", "-qm", "x")
	start := func() {
		t.Helper()
		cmd := exec.Command(binary)
		cmd.Env = append(os.Environ(), "SCIA_TOOLS_ROOT="+root, "CLAUDE_ENV_FILE="+environment)
		cmd.Stdin = strings.NewReader(`{"session_id":"a-session","source":"startup"}`)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("%v: %s", err, out)
		}
	}
	home := filepath.Join(root, ".git/scia-agent")
	// 別のMacの設定がなければ、どのビルドも、このMacで走らせるままにする。
	start()
	if _, err := os.Stat(environment); !os.IsNotExist(err) {
		t.Fatal("changed the environment without another Mac")
	}
	if err := os.WriteFile(filepath.Join(root, ".git", testdispatch.ConfigName), nil, 0644); err != nil {
		t.Fatal(err)
	}
	start()
	start()
	if !Shimmed(home, "a-session") || Shimmed(home, "another-session") || Shimmed(home, "../sessions") {
		t.Fatal("remembers the wrong sessions")
	}
	bin := filepath.Join(home, "bin")
	path := execute("sh", "-c", `. "$1"; . "$1"; echo "$PATH"`, "sh", environment)
	if !strings.HasPrefix(path, bin+":") || strings.Count(path, bin) != 1 {
		t.Fatalf("PATH: %s", path)
	}
	// Claude Codeは、/shell-snapshots/の中のファイルを読ませたシェルで、打たれた文面を走らせる。
	cmd := exec.Command("sh", "-c", `. "$1"; swift test`, "/shell-snapshots/", environment)
	cmd.Dir = root
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Run(); err == nil || !strings.Contains(stderr.String(), Entry(home)+" remote -- swift test\n") {
		t.Fatalf("%v: %s", err, stderr.String())
	}

	// branchで変えても入れ替えず、mainが変われば入れ替える。
	version := func() string {
		data, err := os.ReadFile(filepath.Join(home, versionName))
		if err != nil {
			t.Fatal(err)
		}
		return strings.TrimSpace(string(data))
	}
	first := version()
	execute("git", "checkout", "-qb", "work")
	if err := os.WriteFile(filepath.Join(root, "Tools/note.txt"), nil, 0644); err != nil {
		t.Fatal(err)
	}
	execute("git", "add", ".")
	execute("git", "-c", "user.name=x", "-c", "user.email=x@example.invalid", "commit", "-qm", "x")
	start()
	if got := version(); got != first || got != execute("git", "rev-parse", "main:Tools") {
		t.Fatalf("version: %s, first %s", got, first)
	}
	execute("git", "branch", "-qf", "main", "HEAD")
	start()
	if got := version(); got == first || got != execute("git", "rev-parse", "main:Tools") {
		t.Fatalf("version: %s, first %s", got, first)
	}

	// mainで差し替えるコマンドが変われば、mainを取り込んでいない作業ツリーで始まったsessionでも、mainのものを置く。
	list := filepath.Join(root, "Tools/internal/agentshim/shell.go")
	source, err := os.ReadFile(list)
	if err != nil {
		t.Fatal(err)
	}
	changed := strings.Replace(string(source), `ShellCommands = []string{"make", `, `ShellCommands = []string{"added", `, 1)
	if changed == string(source) {
		t.Fatal("did not find the commands")
	}
	if err := os.WriteFile(list, []byte(changed), 0644); err != nil {
		t.Fatal(err)
	}
	execute("git", "-c", "user.name=x", "-c", "user.email=x@example.invalid", "commit", "-qam", "x")
	execute("git", "branch", "-qf", "main", "HEAD")
	start()
	want := append([]string{"added"}, agentshim.ShellCommands[1:]...)
	if got := execute("ls", bin); got != strings.Join(want, "\n") {
		t.Fatalf("commands: %s", got)
	}
}

func tools(t *testing.T, name string) string {
	t.Helper()
	path, err := filepath.Abs(filepath.Join("../..", name))
	if err != nil {
		t.Fatal(err)
	}
	return path
}
