package guards

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"scia.tools/internal/agentshell"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/buildcommand"
	"scia.tools/internal/shelltext"
	"scia.tools/internal/tool"
	"scia.tools/internal/transcript"
	"slices"
	"strings"
	"time"
)

// このMacのシェルでコマンドを走らせるツール。terminalToolのシェルには、SessionStartのhookが用意したPATHが届かない
const terminalTool = "mcp__terminal__run_in_terminal"

// 本物のxcodebuildでビルドするツール
const simulatorBuildTool = "mcp__Claude_Code_iOS_Simulator__build"

var shellTools = []string{"Bash", "Monitor", terminalTool}

// 入口に、このMacで走らせると決めさせる環境変数。使ってよいのは、ユーザーのシェルだけ
const forcesHere = "SCIA_REMOTE_TEST=local"

// stopped は、走らせるとこのMacでコンパイルするコマンドと、別のMacで走らせる打ち方。
type stopped struct {
	shelltext.Command
	// 入口に置き換える部分と、置き換えるもの。空なら、コマンドの前に付ける
	replaced, with string
	// 代わりに打つmakeのターゲット
	instead string
}

// localBuild は、文面をdirectoryで走らせると、このMacでコンパイルするコマンドを返す。shimmedは、PATHの先頭に差し替えるコマンドのあるシェルか。
func localBuild(text, directory string, shimmed bool) *stopped {
	for _, c := range shelltext.CommandsWithScripts(text, directory) {
		if found := inspect(c, directory, shimmed); found != nil {
			return found
		}
	}
	return nil
}

func inspect(c shelltext.Command, start string, shimmed bool) *stopped {
	for _, routed := range shelltext.CommandsWithScripts(agentshim.Words(routedCommand(c.Words)), c.Directory) {
		// 入口がこのMacで走らせる。名前だけで呼んだものは、入口が別のMacへ回すか、差し替えたコマンドが止める。
		if found := inspect(routed, start, true); found != nil && (routed.OwnPath || strings.Contains(routed.Words[0], "/")) {
			return found
		}
	}
	name, args := buildcommand.Resolve(c.Name(), c.Words[1:])
	// PATHの先頭に差し替えるコマンドがあれば、中で名前で起動するビルドも止まる。
	shadowed := shimmed && !c.OwnPath
	byName := shadowed && !strings.Contains(c.Words[0], "/")
	switch {
	case forced(c):
		return &stopped{Command: c}
	case name == "make" && !byName:
		return inspectMake(c, start)
	case strings.HasSuffix(c.Words[0], "Tools/run") && !shadowed:
		return inspectTool(c)
	case !slices.Contains(agentshim.ShellCommands, name) || name == "make":
		return nil
	case byName && buildcommand.Compiles(name, args), !byName && buildcommand.MayCompile(name, args):
		return &stopped{Command: c}
	}
	return nil
}

// routedCommand は、入口のremote-buildの呼び出しなら、渡されたコマンドを返す。
func routedCommand(words []string) []string {
	if strings.HasSuffix(words[0], "Tools/run") {
		words = words[1:]
	}
	if len(words) < 2 || filepath.Base(words[0]) != agentshim.EntryName || words[1] != "remote-build" {
		return nil
	}
	if end := slices.Index(words, "--"); end > 0 {
		return words[end+1:]
	}
	return nil
}

// forced は、入口にこのMacで走らせると決めさせるコマンドかを返す。
func forced(c shelltext.Command) bool {
	return slices.Contains(c.Environment, forcesHere) || (c.Name() == "export" && slices.Contains(c.Words[1:], forcesHere))
}

// inspectMake は、入口を通さずに走るmakeを調べる。
func inspectMake(c shelltext.Command, start string) *stopped {
	m, directory := buildcommand.ParseMake(c.Words[1:]), c.Directory
	m.Variables = slices.Concat(c.Environment, m.Variables)
	if _, err := os.Stat(m.Root(directory)); err != nil {
		// cdや-Cの行き先が、文面からは決まらないか、文面の中で作られる。文面を走らせ始める場所のリポジトリとみなす。
		directory, m.Directory = repositoryTop(start), ""
	}
	for _, goal := range m.Routes(directory) {
		switch target := buildcommand.GoalNamed(goal); {
		case target.Place == buildcommand.Internal:
			return &stopped{Command: c, instead: target.Instead}
		case target.Place == buildcommand.Here, target.Place == buildcommand.Dispatched && !m.SelectsTests(goal) && configured(m.Root(directory)):
			// 後者は、Makefileが入口を呼ぶ。
		default:
			return &stopped{Command: c, replaced: "make", with: "make"}
		}
	}
	return nil
}

// inspectTool は、差し替えるコマンドのないシェルで打ったTools/runを調べる。
func inspectTool(c shelltext.Command) *stopped {
	args := c.Words[1:]
	if compiles, target := buildcommand.Tool(args); compiles {
		return &stopped{Command: c, instead: target}
	}
	if typed, selects := selectedByEntry(args); selects {
		return &stopped{Command: c, replaced: agentshim.Words(c.Words), with: typed}
	}
	root := strings.TrimSuffix(c.Words[0], "Tools/run")
	if !filepath.IsAbs(root) {
		root = filepath.Join(c.Directory, root)
	}
	if len(args) > 1 && args[0] == agentshim.EntryName && !configured(root) {
		return &stopped{Command: c, replaced: "Tools/run " + agentshim.EntryName}
	}
	return nil
}

// selectedByEntry は、端末かテストを選んだmakeのために、Makefileが入口を呼ぶ形なら、代わりに打つmakeを返す。入口は、差し替えるコマンドのないシェルをユーザーのターミナルとみなして、手元の端末で走らせる。
func selectedByEntry(args []string) (string, bool) {
	if len(args) < 4 || args[0] != agentshim.EntryName || args[1] != "dispatch" || strings.Join(args[3:min(5, len(args))], "") == "" {
		return "", false
	}
	words := []string{"make", args[2]}
	for i, name := range []string{"SIM", "ONLY"} {
		if value := args[3:]; i < len(value) {
			words = append(words, name+"="+value[i])
		}
	}
	return agentshim.Words(words), true
}

// configured は、rootの入口が、別のMacに頼めるかを返す。git cloneした複製には、別のMacの設定がないので、その中の入口はその場で走らせる。
func configured(root string) bool {
	home, err := agentshell.HomeOf(root)
	return err != nil || home != ""
}

// how は、別のMacで走らせる打ち方を返す。entryは、入口のパス。
func (s *stopped) how(entry string) string {
	name, args := buildcommand.Resolve(s.Name(), s.Words[1:])
	switch {
	case s.instead != "":
		return "手元の端末を使うものや、ほかのターゲットが走らせるものは、直接は打ちません。代わりに次を打ちます。\n  " + agentshim.Words([]string{entry, "make", s.instead})
	case s.replaced != "":
		return "そのコマンドの" + s.replaced + "を、次に置き換えて打つと、別のMacで走ります。\n  " + strings.TrimSpace(agentshim.Word(entry)+" "+s.with)
	}
	command := append([]string{name}, args...)
	prefix, routed, err := agentshim.Route(entry, command, s.Directory)
	if err != nil {
		return err.Error()
	}
	how := "そのコマンドの前に次を付けて"
	if whole := append(slices.Clone(s.Environment), routed...); name == "xcodebuild" && !slices.ContainsFunc(whole, expanded.MatchString) {
		how, prefix = "次のように", prefix+" "+agentshim.Words(whole)
	}
	return strings.TrimSpace("同じ場所で" + how + "打つと、別のMacで走ります。\n  " + prefix + "\n" + agentshim.Received(command))
}

// シェルが展開するもの。残っている語を引用符で囲むと、別の意味になる
var expanded = regexp.MustCompile("^~|=~|[$`*?{]")

// 入口を用意するのを待つ時間。hookは、設定にある20秒を過ぎると、止めるはずのコマンドを走らせてしまう
const prepareLimit = 10 * time.Second

// stopBuild は、このMacでコンパイルするコマンドを止める。
func stopBuild(p Payload, text, directory string) error {
	if localBuild(text, directory, false) == nil {
		return nil
	}
	home, err := agentshell.Home()
	if err != nil || home == "" {
		return err
	}
	found := localBuild(text, directory, p.ToolName != terminalTool && agentshell.Shimmed(home, p.Session))
	if found == nil {
		return nil
	}
	command := strings.Join(found.Written, " ")
	if found.Script != "" {
		command += "（" + filepath.Base(found.Script) + "の中）"
	}
	if forced(found.Command) {
		fmt.Fprintf(os.Stderr, "error: %sは、agentのシェルでは使えないので止めました: %s\n外して打つと、別のMacで走ります。\n", forcesHere, command)
		return tool.ExitCode(2)
	}
	fmt.Fprint(os.Stderr, agentshim.Explanation(command, found.how(preparedEntry(home))))
	return tool.ExitCode(2)
}

// preparedEntry は、打ち方に書く入口を用意し、そのパスを返す。
func preparedEntry(home string) string {
	ctx, cancel := context.WithTimeout(context.Background(), prepareLimit)
	defer cancel()
	if err := agentshell.Prepare(ctx, home); err != nil {
		fmt.Fprintf(os.Stderr, "別のMacに頼むコマンドを用意できませんでした: %v\n", err)
	}
	return agentshell.Entry(home)
}

// stopSimulatorBuild は、シミュレーターのツールのビルドを止める。
func stopSimulatorBuild(p Payload) error {
	if transcript.String(p.ToolInput, "action") == "build_status" {
		return nil
	}
	home, err := agentshell.Home()
	if err != nil || home == "" {
		return err
	}
	fmt.Fprint(os.Stderr, agentshim.Explanation("シミュレーターのツールのビルド", "代わりに次を打つと別のMacでビルドし、アプリが手元に届きます。届いた.appは、シミュレーターのツールのlaunchのapp_pathに渡します。\n  "+simulatorBuild(p, preparedEntry(home))))
	return tool.ExitCode(2)
}

// simulatorBuild は、シミュレーターのツールに頼まれたビルドの代わりに打つものを返す。
func simulatorBuild(p Payload, entry string) string {
	option, path := "-project", transcript.String(p.ToolInput, "project_path")
	if workspace := transcript.String(p.ToolInput, "workspace_path"); workspace != "" {
		option, path = "-workspace", workspace
	}
	directory := p.CWD
	if path != "" {
		if !filepath.IsAbs(path) {
			path = filepath.Join(p.CWD, path)
		}
		directory = filepath.Dir(path)
	}
	scheme, configuration := transcript.String(p.ToolInput, "scheme"), transcript.String(p.ToolInput, "configuration")
	if configuration == "" {
		configuration = "Debug"
	}
	start := agentshim.Words([]string{"cd", directory}) + " && "
	if directory == p.CWD {
		start = ""
	}
	if buildcommand.IsScia(directory) && (scheme == "" || scheme == "Scia") && configuration == "Debug" {
		return start + "make build"
	}
	command := []string{"xcodebuild"}
	if path != "" {
		command = append(command, option, filepath.Base(path))
	}
	if scheme == "" && buildcommand.IsScia(directory) {
		scheme = "Scia"
	}
	if scheme != "" {
		command = append(command, "-scheme", scheme)
	}
	prefix, command, err := agentshim.Route(entry, append(command, "-configuration", configuration, "-destination", "generic/platform=iOS Simulator", "build"), directory)
	if err != nil {
		return err.Error()
	}
	return start + prefix + " " + agentshim.Words(command)
}
