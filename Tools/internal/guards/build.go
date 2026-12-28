package guards

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"scia.tools/internal/agentshell"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/buildcommand"
	"scia.tools/internal/shelltext"
	"scia.tools/internal/tool"
	"slices"
	"strings"
)

// このMacのシェルでコマンドを走らせるツール。terminalToolのシェルには、SessionStartのhookが用意したPATHが届かない
const terminalTool = "mcp__terminal__run_in_terminal"

var shellTools = []string{"Bash", "Monitor", terminalTool}

// 入口に、このMacで走らせると決めさせる環境変数。使ってよいのは、ユーザーのシェルだけ
const forcesHere = "SCIA_REMOTE_TEST=local"

// localBuild は、文面をdirectoryで走らせると、このMacでコンパイルするコマンドを返す。shimmedは、PATHの先頭に差し替えるコマンドのあるシェルか。
func localBuild(text, directory string, shimmed bool) *shelltext.Command {
	for _, c := range shelltext.CommandsWithScripts(text, directory) {
		name, args := buildcommand.Resolve(c.Name(), c.Words[1:])
		// 差し替えたコマンドが先に見つかるので、コンパイルするターゲットは別のMacで走り、ほかのコマンドの中のビルドは止まる。
		shadowed := shimmed && !c.OwnPath
		switch {
		case slices.Contains(c.Environment, forcesHere), name == "export" && slices.Contains(args, forcesHere):
			return &c
		case name == "make":
			if !(shadowed && !strings.Contains(c.Words[0], "/")) && makesHere(buildcommand.ParseMake(args), c.Directory, directory) {
				return &c
			}
		case strings.HasSuffix(c.Words[0], "Tools/run"):
			if !shadowed && buildcommand.ToolCompiles(args) {
				return &c
			}
		case slices.Contains(agentshim.ShellCommands, name) && buildcommand.Compiles(name, args):
			return &c
		}
	}
	return nil
}

// makesHere は、directoryで呼んだmakeが、入口を通さずにこのMacでコンパイルするかを返す。
func makesHere(m buildcommand.Make, directory, start string) bool {
	if strings.ContainsAny(directory+m.Directory, "$`") {
		// cdや-Cの行き先が、文面からは決まらない。文面を走らせ始める場所のリポジトリとみなす。
		directory, m.Directory = repositoryTop(start), ""
	}
	return slices.ContainsFunc(m.Places(directory), func(place buildcommand.Place) bool {
		return place == buildcommand.Remote || place == buildcommand.Internal
	})
}

// stopBuild は、このMacでコンパイルするコマンドを止める。
func stopBuild(p Payload, text, directory string) error {
	if localBuild(text, directory, false) == nil {
		return nil
	}
	home, err := agentshell.Home()
	if err != nil || home == "" {
		return err
	}
	c := localBuild(text, directory, p.ToolName != terminalTool && agentshell.Shimmed(home, p.Session))
	if c == nil {
		return nil
	}
	if err := agentshell.Prepare(context.Background(), home); err != nil {
		fmt.Fprintf(os.Stderr, "別のMacに頼むコマンドを用意できませんでした: %v\n", err)
	}
	found := strings.Join(c.Words, " ")
	if c.Script != "" {
		found += "（" + filepath.Base(c.Script) + "の中）"
	}
	if c.Name() == "export" || slices.Contains(c.Environment, forcesHere) {
		fmt.Fprintf(os.Stderr, "error: %sは、agentのシェルでは使えないので止めました: %s\n外して打つと、別のMacで走ります。\n", forcesHere, found)
		return tool.ExitCode(2)
	}
	entry := agentshell.Entry(home)
	name, args := buildcommand.Resolve(c.Name(), c.Words[1:])
	how := "同じ場所で、そのコマンドの前に次を付けて打つと、別のMacで走ります。\n  " + agentshim.Prefix(entry, append([]string{name}, args...), c.Directory)
	if target, instead := buildcommand.ParseMake(args).Internal(); name == "make" && target != "" {
		how = "make " + target + "は、ほかのターゲットや入口が走らせるものです。代わりに次を打ちます。\n  " + agentshim.Words([]string{entry, "make", instead})
	}
	fmt.Fprint(os.Stderr, agentshim.Explanation(found, how))
	return tool.ExitCode(2)
}
