package agentshim

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"slices"
	"strings"
)

// HomeName は、agentのシェルで使う入口と差し替えるコマンドを置く、Sciaの共有の.gitの中のフォルダー。checkoutしているcommitに左右されないよう、作業ツリーの外に置く。
const HomeName = "scia-agent"

// ShellCommands は、agentのシェルで差し替えるコマンド。
var ShellCommands = []string{"make", "swift", "swiftc", "xcodebuild", "xcrun"}

// LeaveShell は、agentのシェルから起動されていれば、PATHから差し替えるコマンドを外し、HomeNameのフォルダーを返す。agentのシェルでなければ空を返す。
// 入口がこのMacで走らせると決めたものは、このあとに起動する。
func LeaveShell() (string, error) {
	home := ""
	for _, dir := range filepath.SplitList(os.Getenv("PATH")) {
		if filepath.Base(dir) == CommandsName && filepath.Base(filepath.Dir(dir)) == HomeName {
			home = filepath.Dir(dir)
			break
		}
	}
	if home == "" {
		return "", nil
	}
	return home, os.Setenv("PATH", strings.Join(pathWithout(filepath.Join(home, CommandsName)), string(filepath.ListSeparator)))
}

// refuse は、コンパイルする呼び出しを止める。
func refuse(entry string, command []string) error {
	directory, err := os.Getwd()
	if err != nil {
		return err
	}
	typed, received := typedCommand(), ""
	prefix, routed := "", command
	if typed == "" {
		received = "\n" + Received(command)
		if prefix, routed, err = Route(entry, command, directory); err == nil {
			// 渡す環境変数は、gitのリポジトリの外では調べられない。
			environment, _ := remotejob.Environment(func(args ...string) *exec.Cmd { return git(startOf(command, directory), args...) })
			typed = Words(append(environment, routed...))
		}
	} else {
		prefix, err = prefixAt(entry, command, directory)
	}
	how := strings.TrimSpace("同じ場所で次のように打つと、別のMacで走ります。\n  " + prefix + " " + typed + received)
	if err != nil {
		how = err.Error()
	}
	fmt.Fprint(os.Stderr, Explanation(Words(command), how))
	return tool.ExitCode(1)
}

var plainWord = regexp.MustCompile(`^[A-Za-z0-9_@%+:,./-][A-Za-z0-9_@%+=:,./-]*$`)

// Word は、文字列を、シェルに打つ1語にする。
func Word(value string) string {
	if plainWord.MatchString(value) {
		return value
	}
	if name, rest, found := strings.Cut(value, "="); found && plainWord.MatchString(name) {
		return name + "=" + quote(rest)
	}
	return quote(value)
}
func quote(value string) string { return "'" + strings.ReplaceAll(value, "'", `'\''`) + "'" }
func Words(values []string) string {
	words := make([]string, len(values))
	for i, value := range values {
		words[i] = Word(value)
	}
	return strings.Join(words, " ")
}

var runTool = regexp.MustCompile(`/DerivedData/tools/([a-z0-9-]+)$`)

// typedCommand は、止めたコマンドが、打たれたmakeかTools/runの中で起動されたものなら、打たれたほうを返す。中のコマンドだけを別のMacで走らせても、打った人の求めた結果にならないため。
func typedCommand() string {
	typed := ""
	for pid, level := os.Getppid(), 0; pid > 1 && level < 20; level++ {
		_, args, err := tool.Arguments(pid)
		if err != nil || slices.ContainsFunc(args, func(arg string) bool { return strings.Contains(arg, "/shell-snapshots/") }) {
			// Claude Codeが、打たれた文面を走らせるシェル。ここより外は、打ったものではない。
			break
		}
		if filepath.Base(args[0]) == "make" {
			typed = Words(append([]string{"make"}, args[1:]...))
		} else if m := runTool.FindStringSubmatch(args[0]); m != nil {
			typed = Words(append([]string{"Tools/run", m[1]}, args[1:]...))
		}
		process, found := tool.FindProcess(pid)
		if !found {
			break
		}
		pid = process.Parent
	}
	return typed
}
