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

const simulatorTool = "mcp__Claude_Code_iOS_Simulator__control"

type Payload struct {
	ToolName       string                     `json:"tool_name"`
	ToolInput      map[string]json.RawMessage `json:"tool_input"`
	CWD            string                     `json:"cwd"`
	Session        string                     `json:"session_id"`
	TranscriptPath string                     `json:"transcript_path"`
	Last           string                     `json:"last_assistant_message"`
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
	input := p.ToolInput
	command := transcript.String(input, "command")
	if slices.Contains(shellTools, p.ToolName) {
		directory := p.CWD
		if given := transcript.String(input, "cwd"); given != "" {
			directory = given
		}
		if err := stopBuild(p, command, directory); err != nil {
			return err
		}
	}
	if p.ToolName == simulatorBuildTool {
		return stopSimulatorBuild(p)
	}
	if p.ToolName == "Bash" {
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
	if p.ToolName != simulatorTool {
		return nil
	}
	top := repositoryTop(p.CWD)
	if top == "" {
		return nil
	}
	action := transcript.String(input, "action")
	if action == "detach" {
		return nil
	}
	device := transcript.String(input, "device")
	if device == "" {
		device = transcript.String(input, "udid")
	}
	reason := ""
	if device == "" {
		reason = "deviceがない。省くと、ほかのスレッドが使っている端末を操作することがある。借りた端末の名前を渡す"
	} else if regexp.MustCompile(`^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$`).MatchString(device) {
		reason = "deviceは、UDIDではなく名前で渡す。貸し借りする端末かを名前で確かめるため"
	} else {
		cmd := exec.Command(filepath.Join(top, "Tools/run"), "sim", "leased", device)
		cmd.Dir = top
		var stderr strings.Builder
		cmd.Stderr = &stderr
		out, err := cmd.Output()
		if err == nil {
			return nil
		}
		reason = strings.TrimSpace(stderr.String())
		if reason == "" {
			reason = strings.TrimSpace(string(out))
		}
		if reason == "" {
			reason = device + "を借りていない"
		}
	}
	if action == "" {
		action = "?"
	}
	fmt.Fprintf(os.Stderr, "シミュレーターのツールの呼び出しを止めた（%s）: %s。Tools/run sim acquireの出力の最後の行で、借りた端末を確かめてから、その名前でもう一度実行する。\n", action, reason)
	return tool.ExitCode(2)
}
func Isolation(args []string) error {
	var p Payload
	if err := json.NewDecoder(os.Stdin).Decode(&p); err != nil {
		return err
	}
	if p.ToolName != "Agent" {
		return nil
	}
	kind := transcript.String(p.ToolInput, "subagent_type")
	if kind == "" {
		kind = "general-purpose"
	}
	isolation := transcript.String(p.ToolInput, "isolation")
	if set("web-fetch", "feature-dev:code-explorer", "feature-dev:code-architect", "feature-dev:code-reviewer")[kind] || isolation == "worktree" || isolation == "remote" {
		return nil
	}
	fmt.Fprintf(os.Stderr, "subagent（%s）を、親と同じworktreeで起動しようとしている。書き込めるsubagentは`isolation: \"worktree\"`を付けて別のworktreeで動かす（AGENTS.mdの「並行して作業するスレッドは、worktreeも分ける」）。\n", kind)
	return tool.ExitCode(2)
}
