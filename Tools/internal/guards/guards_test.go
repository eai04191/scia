package guards

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/commandtest"
	"scia.tools/internal/tool"
	"slices"
	"strings"
	"testing"
)

func TestCommands(t *testing.T) {
	data, err := os.ReadFile("testdata/sim-commands.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases map[string][]string
	if err = json.Unmarshal(data, &cases); err != nil {
		t.Fatal(err)
	}
	for command, want := range cases {
		if got := DirectOperations(command, "simctl"); !slices.Equal(got, want) {
			t.Errorf("%s: %v want %v", command, got, want)
		}
	}
}

func TestAgentDeviceCommands(t *testing.T) {
	for command, want := range map[string]bool{
		"agent-device open net.mizle.scia":                               true,
		"agent-device --config /tmp/a.json --session x tap 1 2":          true,
		"npx -y agent-device@1.2.3 open net.mizle.scia":                  true,
		"pnpm dlx agent-device snapshot":                                 true,
		"node /x/bin/agent-device.mjs --config a --session b screenshot": true,
		"ELECTRON_RUN_AS_NODE=1 '/Applications/T3 Code (Beta).app/Contents/MacOS/T3 Code (Beta)' '/x/agent-device-launcher.mjs' --session b tap 1 2": true,
		"cd /tmp && agent-device tap 1 2":        true,
		"agent-device type -- --help":            true,
		"agent-device --help":                    false,
		"agent-device help tap":                  false,
		"which agent-device":                     false,
		"rg agent-device docs":                   false,
		"cat /x/agent-device-launcher.mjs":       false,
		"node build.mjs agent-device":            false,
		"echo 'agent-device open x' > notes.txt": false,
	} {
		if got := len(DirectOperations(command, "agent-device")) > 0; got != want {
			t.Errorf("%s: %v want %v", command, got, want)
		}
	}
}

func TestGuardsOfT3Tools(t *testing.T) {
	commandtest.OpenSources(t)
	dir := t.TempDir()
	scia, other := filepath.Join(dir, "scia"), filepath.Join(dir, "other")
	for _, repository := range []string{scia, other} {
		if out, err := exec.Command("git", "init", "-q", repository).CombinedOutput(); err != nil {
			t.Fatalf("%v: %s", err, out)
		}
	}
	write(t, filepath.Join(scia, "Tools/cmd/sim/main.go"), "")
	for _, name := range []string{"sim-lease-guard", "agent-isolation-guard"} {
		if out, err := exec.Command("go", "build", "-o", filepath.Join(dir, name), "../../cmd/"+name).CombinedOutput(); err != nil {
			t.Fatalf("%v: %s", err, out)
		}
	}
	for _, tc := range []struct {
		guard, tool, cwd string
		input            map[string]string
		// 止めるときに案内するもの。空なら止めない
		want string
	}{
		{"sim-lease-guard", "mcp__t3-code__device_open", scia, nil, "Tools/run sim axe"},
		{"sim-lease-guard", "mcp__t3_code__device_close", scia, nil, "Tools/run sim axe"},
		{"sim-lease-guard", "mcp__t3-code__device_list", scia, nil, ""},
		{"sim-lease-guard", "mcp__t3-code__device_open", other, nil, ""},
		{"sim-lease-guard", "Bash", scia, map[string]string{"command": "agent-device tap 1 2"}, "Tools/run sim axe"},
		{"sim-lease-guard", "Monitor", scia, map[string]string{"command": "agent-device logs"}, "Tools/run sim axe"},
		{"sim-lease-guard", "Bash", other, map[string]string{"command": "agent-device tap 1 2"}, ""},
		{"agent-isolation-guard", "mcp__t3-code__delegate_task", scia, map[string]string{"task": "x"}, "isolation"},
		{"agent-isolation-guard", "mcp__t3_code__delegate_task", scia, map[string]string{"task": "x", "isolation": "shared", "role": "implementation"}, "isolation"},
		{"agent-isolation-guard", "mcp__t3-code__delegate_task", scia, map[string]string{"task": "x", "isolation": "worktree"}, ""},
		{"agent-isolation-guard", "mcp__t3-code__delegate_task", scia, map[string]string{"task": "x", "role": "research"}, ""},
		{"agent-isolation-guard", "mcp__t3-code__delegate_task", scia, map[string]string{"task": "x", "role": "review"}, ""},
		{"agent-isolation-guard", "Agent", scia, map[string]string{"prompt": "x"}, "isolation"},
	} {
		payload, err := json.Marshal(map[string]any{"cwd": tc.cwd, "tool_name": tc.tool, "tool_input": tc.input})
		if err != nil {
			t.Fatal(err)
		}
		cmd := exec.Command(filepath.Join(dir, tc.guard))
		cmd.Env = append(os.Environ(), "SCIA_TOOLS_ROOT="+scia)
		cmd.Stdin = bytes.NewReader(payload)
		var stderr bytes.Buffer
		cmd.Stderr = &stderr
		if code := tool.Code(cmd.Run()); (code == 2) != (tc.want != "") || code != 0 && code != 2 || !strings.Contains(stderr.String(), tc.want) {
			t.Errorf("%s %s %v: exit %d: %s", tc.guard, tc.tool, tc.input, code, stderr.String())
		}
	}
}
