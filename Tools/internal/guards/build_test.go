package guards

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/commandtest"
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
	// make checkの中で走らせると、端末の名前が環境変数で届く。
	t.Setenv("SIM", "")
	t.Setenv("ONLY", "")
	data, err := os.ReadFile("testdata/build-commands.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases map[string][2]string
	if err = json.Unmarshal(data, &cases); err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	if out, err := exec.Command("git", "init", "-q", filepath.Join(dir, "scia")).CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	write(t, filepath.Join(dir, "scia/.git/scia-remote-test.conf"), "")
	write(t, filepath.Join(dir, "scia/Tools/cmd/sim/main.go"), "")
	write(t, filepath.Join(dir, "scia/project.yml"), "")
	write(t, filepath.Join(dir, "scia/Packages/SciaCore/Package.swift"), "")
	write(t, filepath.Join(dir, "scia/build.sh"), "set -e\ncd Packages/SciaCore\nswift build\n")
	write(t, filepath.Join(dir, "scia/typecheck.sh"), "#!/bin/bash\nD=/Applications/Xcode.app\n\"$D/usr/bin/swiftc\" -typecheck \"$N\"/core/*.swift 2>&1 | head\n")
	write(t, filepath.Join(dir, "scia/make.sh"), "make lint\n")
	write(t, filepath.Join(dir, "scia/login.sh"), "#!/bin/zsh -l\nmake lint\n")
	write(t, filepath.Join(dir, "scia/array.sh"), "files=(\"$1\" Sources/*.swift)\n/usr/bin/swiftc \"${files[@]}\"\n")
	write(t, filepath.Join(dir, "scia/arguments.sh"), "swiftc \"$@\" -o tool\n")
	write(t, filepath.Join(dir, "other/Makefile"), "")
	for text, want := range cases {
		for i, shimmed := range []bool{true, false} {
			got := ""
			if c := localBuild(text, filepath.Join(dir, "scia"), shimmed); c != nil {
				got = strings.Join(c.Written, " ")
			}
			if got != want[i] {
				t.Errorf("%s (shimmed: %v): %q, want %q", text, shimmed, got, want[i])
			}
		}
	}
}

func TestLeaseGuardStopsBuildsOfEveryTool(t *testing.T) {
	commandtest.OpenSources(t)
	dir := t.TempDir()
	dir, err := filepath.EvalSymlinks(dir)
	if err != nil {
		t.Fatal(err)
	}
	guard, root, outside, clone := filepath.Join(dir, "sim-lease-guard"), filepath.Join(dir, "scia"), filepath.Join(dir, "outside"), filepath.Join(dir, "clone")
	if out, err := exec.Command("go", "build", "-o", guard, "../../cmd/sim-lease-guard").CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	for _, repository := range []string{root, clone} {
		if out, err := exec.Command("git", "init", "-q", "-b", "main", repository).CombinedOutput(); err != nil {
			t.Fatalf("%v: %s", err, out)
		}
		write(t, filepath.Join(repository, "project.yml"), "")
		write(t, filepath.Join(repository, "Packages/SciaCore/Package.swift"), "")
		write(t, filepath.Join(repository, "Makefile"), "generate:\n\ttrue\nmac-app: generate\n\txcodebuild -scheme $(NAME) build\n")
	}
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
	entry := filepath.Join(root, ".git/scia-agent/test-dispatch")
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
		{"terminal panel", terminalTool, "claude", outside, map[string]string{"command": "make lint", "cwd": root}, entry + " make\n"},
		{"codex", "Bash", "codex", root, map[string]string{"command": "make lint"}, entry + " make\n"},
		{"codex, chosen tests", "Bash", "codex", root, map[string]string{"command": "make test ONLY=A"}, entry + " make\n"},
		{"codex, tool on a simulator", "Bash", "codex", root, map[string]string{"command": "Tools/run system-ui-check 'Scia 1'"}, entry + " make test\n"},
		{"codex, target that asks the entry", "Bash", "codex", root, map[string]string{"command": "make check"}, ""},
		{"codex, tests asked of the entry", "Bash", "codex", root, map[string]string{"command": "Tools/run test-dispatch dispatch test 'Scia 1' '' | tail"}, "\n  " + entry + " make test SIM='Scia 1' ONLY=\n"},
		{"codex, the same target in a clone", "Bash", "codex", clone, map[string]string{"command": "make check"}, entry + " make\n"},
		{"codex, entry of a clone", "Bash", "codex", root, map[string]string{"command": "cd ../clone && Tools/run test-dispatch remote -- swift test"}, "を、次に置き換えて打つと、別のMacで走ります。\n  " + entry + "\n"},
		{"codex, entry of the repository", "Bash", "codex", root, map[string]string{"command": "Tools/run test-dispatch remote -- swift test"}, ""},
		{"entry of a clone in a shell with the commands", "Bash", "claude", clone, map[string]string{"command": "Tools/run test-dispatch remote -- swift test"}, ""},
		{"codex, internal target", "Bash", "codex", root, map[string]string{"command": "make test-on-sim SIM=x"}, entry + " make test\n"},
		{"xcodebuild in the shell", "Bash", "claude", outside, map[string]string{"command": "X=1 xcodebuild -scheme 'An App' test"}, "\n  " + entry + " remote-build --root " + outside + " -- X=1 xcodebuild -derivedDataPath DerivedData -scheme 'An App' test\n"},
		{"xcodebuild that does not go through the PATH", "Bash", "claude", outside, map[string]string{"command": "xcrun xcodebuild -scheme App build"}, "\n  " + entry + " remote-build --root " + outside + " -- xcodebuild -derivedDataPath DerivedData -scheme App build\n"},
		{"xcodebuild with arguments the text does not tell", "Bash", "claude", outside, map[string]string{"command": "xcodebuild $ARGS build"}, "\n  " + entry + " remote-build --root " + outside + " --\n"},
		{"xcodebuild with a path the shell expands", "Bash", "claude", outside, map[string]string{"command": "xcodebuild -project ~/App.xcodeproj build"}, "\n  " + entry + " remote-build --root " + outside + " --\n"},
		{"codex, target outside the table", "Bash", "codex", root, map[string]string{"command": "make mac-app NAME=App"}, entry + " make\n"},
		{"codex, target outside the table that builds nothing", "Bash", "codex", root, map[string]string{"command": "make generate"}, ""},
		{"build of the simulator tool", simulatorBuildTool, "claude", root, map[string]string{"action": "build", "project_path": filepath.Join(root, "Scia.xcodeproj"), "scheme": "Scia"}, "\n  make build\n"},
		{"build of another worktree by the simulator tool", simulatorBuildTool, "claude", root, map[string]string{"action": "build", "project_path": filepath.Join(clone, "Scia.xcodeproj"), "scheme": "Scia"}, "\n  cd " + clone + " && make build\n"},
		{"build by the simulator tool from a package", simulatorBuildTool, "claude", filepath.Join(root, "Packages/SciaCore"), map[string]string{"action": "build", "project_path": filepath.Join(root, "Scia.xcodeproj"), "configuration": "Debug"}, "\n  cd " + root + " && make build\n"},
		{"Release build by the simulator tool", simulatorBuildTool, "claude", root, map[string]string{"action": "build", "project_path": filepath.Join(root, "Scia.xcodeproj"), "scheme": "Scia", "configuration": "Release"},
			entry + " remote-build -- xcodebuild -derivedDataPath DerivedData -project Scia.xcodeproj -scheme Scia -configuration Release -destination generic/platform='iOS Simulator' build\n"},
		{"Release build without a scheme by the simulator tool", simulatorBuildTool, "claude", root, map[string]string{"action": "build", "project_path": filepath.Join(root, "Scia.xcodeproj"), "configuration": "Release"}, " -project Scia.xcodeproj -scheme Scia -configuration Release "},
		{"Release build without a project by the simulator tool", simulatorBuildTool, "claude", root, map[string]string{"action": "build", "configuration": "Release"}, " -- xcodebuild -derivedDataPath DerivedData -scheme Scia -configuration Release "},
		{"build of another scheme by the simulator tool", simulatorBuildTool, "claude", root, map[string]string{"action": "build", "project_path": filepath.Join(root, "Scia.xcodeproj"), "scheme": "SciaPromo"}, " -scheme SciaPromo -configuration Debug "},
		{"build of another project by the simulator tool", simulatorBuildTool, "claude", root, map[string]string{"action": "build", "project_path": filepath.Join(outside, "App.xcodeproj"), "scheme": "An App"},
			"cd " + outside + " && " + entry + " remote-build --root " + outside + " -- xcodebuild -derivedDataPath DerivedData -project App.xcodeproj -scheme 'An App' -configuration Debug -destination generic/platform='iOS Simulator' build\n"},
		{"status of a build of the simulator tool", simulatorBuildTool, "claude", root, map[string]string{"action": "build_status", "build_id": "1"}, ""},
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
