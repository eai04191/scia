package guards

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/tool"
	"scia.tools/internal/transcript"
	"slices"
	"strings"
)

// T3 Codeのツール。サーバーの名前は、Claude Codeではt3-code、Codexではt3_codeになる
var t3Tool = regexp.MustCompile(`^mcp__t3[-_]code__(\w+)$`)

type Payload struct {
	ToolName  string                     `json:"tool_name"`
	ToolInput map[string]json.RawMessage `json:"tool_input"`
	CWD       string                     `json:"cwd"`
	Session   string                     `json:"session_id"`
}

// t3 は、T3 Codeのツールなら、サーバーの名前を除いた名前を返す。
func (p Payload) t3() string {
	if found := t3Tool.FindStringSubmatch(p.ToolName); found != nil {
		return found[1]
	}
	return ""
}

func repositoryTop(cwd string) string {
	cmd := exec.Command("git", "rev-parse", "--show-toplevel")
	cmd.Dir = cwd
	data, err := cmd.Output()
	if err != nil {
		return ""
	}
	root := strings.TrimSpace(string(data))
	if _, err := os.Stat(filepath.Join(root, "Tools/cmd/sim/main.go")); err != nil {
		return ""
	}
	return root
}
func Lease(args []string) error {
	if handled, err := tool.SelfTest(args, "guards", "self-test OK"); handled {
		return err
	}
	var p Payload
	if err := json.NewDecoder(os.Stdin).Decode(&p); err != nil {
		return err
	}
	if name := p.t3(); name == "device_open" || name == "device_close" {
		return stopDevice(p, "T3 Codeの端末ツール（"+name+"）")
	}
	if !slices.Contains(shellTools, p.ToolName) {
		return nil
	}
	command := transcript.String(p.ToolInput, "command")
	if err := stopBuild(p, command, p.CWD); err != nil {
		return err
	}
	if len(DirectOperations(command, "agent-device")) > 0 {
		return stopDevice(p, "agent-deviceの操作")
	}
	if p.ToolName != "Bash" {
		return nil
	}
	operations := DirectOperations(command, "simctl")
	axe := DirectOperations(command, "axe")
	if len(operations)+len(axe) == 0 || repositoryTop(p.CWD) == "" {
		return nil
	}
	if len(axe) > 0 {
		fmt.Fprintln(os.Stderr, "AXeの直接の操作を止めた。Tools/run sim axe '<借りた端末>' <操作> <引数...>を使う。--udidは渡さない。")
	} else {
		fmt.Fprintf(os.Stderr, "xcrun simctl %sの直接の呼び出しを止めた。端末に命令を送るsimctlは、貸し借りを確かめるTools/run sim ctl '<借りた端末>' %s <引数...>で送る。Tools/run sim acquireの出力の最後の行で、借りた端末を確かめてから、次のコマンドで送る。\n", operations[0], operations[0])
	}
	return tool.ExitCode(2)
}

// stopDevice は、貸し借りを確かめずに端末を操作するものを止める。
func stopDevice(p Payload, what string) error {
	if repositoryTop(p.CWD) == "" {
		return nil
	}
	fmt.Fprintf(os.Stderr, "%sを止めた。貸し借りを確かめないので、ほかのスレッドが使っている端末を操作することがある。Tools/run sim acquireで端末を借り、Tools/run sim axe '<借りた端末>' <操作> <引数...>で操作する。\n", what)
	return tool.ExitCode(2)
}

func Isolation(args []string) error {
	var p Payload
	if err := json.NewDecoder(os.Stdin).Decode(&p); err != nil {
		return err
	}
	isolation := transcript.String(p.ToolInput, "isolation")
	if p.t3() == "delegate_task" {
		role := transcript.String(p.ToolInput, "role")
		if isolation == "worktree" || role == "research" || role == "review" {
			return nil
		}
		fmt.Fprintln(os.Stderr, "delegate_taskの子を、親と同じworktreeで起動しようとしている。書き込む子は`isolation: \"worktree\"`を付けて別のworktreeで動かす。読むだけの子は`role`に`research`か`review`を付ける。")
		return tool.ExitCode(2)
	}
	if p.ToolName != "Agent" {
		return nil
	}
	kind := transcript.String(p.ToolInput, "subagent_type")
	if kind == "" {
		kind = "general-purpose"
	}
	if set("web-fetch", "feature-dev:code-explorer", "feature-dev:code-architect", "feature-dev:code-reviewer")[kind] || isolation == "worktree" || isolation == "remote" {
		return nil
	}
	fmt.Fprintf(os.Stderr, "subagent（%s）を、親と同じworktreeで起動しようとしている。書き込めるsubagentは`isolation: \"worktree\"`を付けて別のworktreeで動かす。\n", kind)
	return tool.ExitCode(2)
}
