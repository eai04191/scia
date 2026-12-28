package guards

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
	"testing"
)

func write(t *testing.T, path, text string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(text), 0644); err != nil {
		t.Fatal(err)
	}
}

// testdata/build-commands.jsonの、文面ごとの値は、差し替えるコマンドのあるシェルと、ないシェルで止めるコマンド。止めないなら空にする。
func TestLocalBuilds(t *testing.T) {
	data, err := os.ReadFile("testdata/build-commands.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases map[string][2]string
	if err = json.Unmarshal(data, &cases); err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	write(t, filepath.Join(dir, "scia/project.yml"), "")
	write(t, filepath.Join(dir, "scia/Packages/SciaCore/Package.swift"), "")
	write(t, filepath.Join(dir, "scia/build.sh"), "set -e\ncd Packages/SciaCore\nswift build\n")
	write(t, filepath.Join(dir, "scia/typecheck.sh"), "#!/bin/bash\nD=/Applications/Xcode.app\n\"$D/usr/bin/swiftc\" -typecheck \"$N\"/core/*.swift 2>&1 | head\n")
	write(t, filepath.Join(dir, "scia/make.sh"), "make lint\n")
	write(t, filepath.Join(dir, "other/Makefile"), "")
	for text, want := range cases {
		for i, shimmed := range []bool{true, false} {
			got := ""
			if c := localBuild(text, filepath.Join(dir, "scia"), shimmed); c != nil {
				got = strings.Join(c.Words, " ")
			}
			if got != want[i] {
				t.Errorf("%s (shimmed: %v): %q, want %q", text, shimmed, got, want[i])
			}
		}
	}
}

func TestLeaseGuardStopsBuildsOfEveryTool(t *testing.T) {
	dir := t.TempDir()
	guard, root, outside := filepath.Join(dir, "sim-lease-guard"), filepath.Join(dir, "scia"), filepath.Join(dir, "outside")
	if out, err := exec.Command("go", "build", "-o", guard, "../../cmd/sim-lease-guard").CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	if out, err := exec.Command("git", "init", "-q", "-b", "main", root).CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	write(t, filepath.Join(root, "project.yml"), "")
	write(t, filepath.Join(root, "Packages/SciaCore/Package.swift"), "")
	write(t, filepath.Join(root, ".git/scia-agent/sessions/claude"), "")
	write(t, filepath.Join(outside, "Package.swift"), "")
	// Codexは、hookを動かすときにturn_idとmodelも渡す。
	run := func(t *testing.T, name, session, cwd string, input map[string]string) (int, string) {
		t.Helper()
		payload, err := json.Marshal(map[string]any{"hook_event_name": "PreToolUse", "session_id": session, "turn_id": "1", "model": "x", "permission_mode": "default", "transcript_path": nil, "cwd": cwd, "tool_name": name, "tool_use_id": "1", "tool_input": input})
		if err != nil {
			t.Fatal(err)
		}
		cmd := exec.Command(guard)
		cmd.Env = append(os.Environ(), "SCIA_TOOLS_ROOT="+root)
		cmd.Stdin = bytes.NewReader(payload)
		var stderr bytes.Buffer
		cmd.Stderr = &stderr
		err = cmd.Run()
		return tool.Code(err), stderr.String()
	}
	if code, text := run(t, "Bash", "codex", root, map[string]string{"command": "swift test"}); code != 0 {
		t.Fatalf("stopped a build without another Mac: %d %s", code, text)
	}
	write(t, filepath.Join(root, ".git/scia-remote-test.conf"), "")
	resolved, err := filepath.EvalSymlinks(root)
	if err != nil {
		t.Fatal(err)
	}
	entry := filepath.Join(resolved, ".git/scia-agent/test-dispatch")
	for _, tc := range []struct {
		name, tool, session, cwd string
		input                    map[string]string
		want                     string
	}{
		{"routed by the shell", "Bash", "claude", root, map[string]string{"command": "make lint"}, ""},
		{"swift in the shell", "Bash", "claude", root, map[string]string{"command": "swift test"}, entry + " remote --\n"},
		{"swift outside the repository", "Bash", "claude", outside, map[string]string{"command": "swift test"}, entry + " remote --root " + outside + " --\n"},
		{"swift in a place the text does not tell", "Bash", "claude", outside, map[string]string{"command": "cd $COPY && swift test"}, entry + " remote --\n"},
		{"swift in a monitor", "Monitor", "claude", root, map[string]string{"command": "swift build"}, entry + " remote --\n"},
		{"terminal panel", terminalTool, "claude", outside, map[string]string{"command": "make lint", "cwd": root}, entry + " remote --\n"},
		{"codex", "Bash", "codex", root, map[string]string{"command": "make lint"}, entry + " remote --\n"},
		{"codex, internal target", "Bash", "codex", root, map[string]string{"command": "make test-on-sim SIM=x"}, entry + " make test\n"},
		{"codex, query", "Bash", "codex", root, map[string]string{"command": "swift --version && make generate"}, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			code, text := run(t, tc.tool, tc.session, tc.cwd, tc.input)
			if (code == 2) != (tc.want != "") || !strings.Contains(text, tc.want) {
				t.Errorf("exit %d: %s", code, text)
			}
		})
	}
}
