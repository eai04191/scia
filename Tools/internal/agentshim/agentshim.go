// Package agentshim は、PATHの先頭に置いて、swiftやxcodebuildの代わりに起動されるコマンド。コンパイルしない呼び出しは本物にそのまま渡す。
package agentshim

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/buildcommand"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"strings"
	"syscall"
)

// 差し替えるコマンドのフォルダーと、sandboxの外で依頼を待つ処理（test-dispatch serve）のソケット。どちらも同じフォルダーに置く
const (
	CommandsName = "bin"
	SocketName   = "dispatch.sock"
)

func Run(args []string) error {
	self, err := os.Executable()
	if err != nil {
		return err
	}
	name, directory := filepath.Base(os.Args[0]), filepath.Dir(self)
	real, err := realCommand(name, directory)
	if err != nil {
		return err
	}
	if !buildcommand.Compiles(name, args) {
		return syscall.Exec(real, append([]string{name}, args...), os.Environ())
	}
	command := append([]string{name}, args...)
	if name == "xcrun" {
		tool, rest := buildcommand.XcrunTool(args)
		command = append([]string{filepath.Base(tool)}, rest...)
	}
	if command[0] != "swift" {
		return fmt.Errorf("error: この複製では%sでビルドできません。swift testを使ってください", command[0])
	}
	return ask(filepath.Join(filepath.Dir(directory), SocketName), command, func() error { return tool.Run(real, args...) })
}

// realCommand は、差し替えたものの次に見つかる、同じ名前のコマンドを返す。
func realCommand(name, directory string) (string, error) {
	own, err := os.Stat(directory)
	if err != nil {
		return "", err
	}
	for _, dir := range filepath.SplitList(os.Getenv("PATH")) {
		if info, err := os.Stat(dir); err != nil || os.SameFile(info, own) {
			continue
		}
		path := filepath.Join(dir, name)
		if info, err := os.Stat(path); err == nil && !info.IsDir() && info.Mode()&0111 != 0 {
			return path, nil
		}
	}
	return "", fmt.Errorf("error: %sが見つかりません", name)
}

// ask は、swiftの呼び出しをsandboxの外に頼み、別のMacで走った結果を返す。外の処理から任されたときだけ、runHereで走らせる。
func ask(socket string, command []string, runHere func() error) error {
	stream, err := net.Dial("unix", socket)
	if err != nil {
		return fmt.Errorf("error: ビルドを頼む処理（test-dispatch serve）に届きません: %w", err)
	}
	defer stream.Close()
	git := func(args ...string) *exec.Cmd { return exec.Command("git", args...) }
	top, err := git("rev-parse", "--show-toplevel").Output()
	if err != nil {
		return fmt.Errorf("error: 複製の外では走らせられません: %w", err)
	}
	root := strings.TrimSpace(string(top))
	prefix, err := git("rev-parse", "--show-prefix").Output()
	if err != nil {
		return err
	}
	environment, err := remotejob.Environment(git)
	if err != nil {
		return err
	}
	conn := remotejob.NewConn(stream, stream)
	request := remotejob.Request{Dir: strings.TrimSpace(string(prefix)), Command: command, Env: environment, Merged: remotejob.MergedOutput()}
	if err := conn.SendJSON(remotejob.KindRequest, request); err != nil {
		return err
	}
	var patch []byte
	for {
		kind, payload, err := conn.Receive()
		if err != nil {
			return fmt.Errorf("error: ビルドを頼む処理（test-dispatch serve）が途中で終わりました: %w", err)
		}
		switch kind {
		case remotejob.KindStdout:
			_, _ = os.Stdout.Write(payload)
		case remotejob.KindStderr:
			_, _ = os.Stderr.Write(payload)
		case remotejob.KindPatch:
			patch = append(patch, payload...)
		case remotejob.KindEvent:
			var event remotejob.Event
			if err := json.Unmarshal(payload, &event); err != nil {
				return err
			}
			if event.Name == remotejob.EventLocal {
				return runHere()
			}
			if event.Code != 0 || len(patch) == 0 {
				return tool.ExitCode(event.Code)
			}
			cmd := exec.Command("git", "apply", "--whitespace=nowarn", "-")
			cmd.Dir, cmd.Stdin, cmd.Stderr = root, bytes.NewReader(patch), os.Stderr
			return cmd.Run()
		}
	}
}
