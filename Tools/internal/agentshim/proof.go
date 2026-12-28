package agentshim

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"os/exec"
	"scia.tools/internal/localrun"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"strings"
)

// ProofCommands は、証明つきのレビューのsandboxの中で差し替えるコマンド。
var ProofCommands = []string{"swift", "swiftc", "xcodebuild", "xcrun"}

// ask は、swiftの呼び出しをsandboxの外に頼み、別のMacで走った結果を返す。外の処理から任されたときだけ、本物のhereを走らせる。
func ask(socket string, command []string, here *exec.Cmd) error {
	if command[0] != "swift" {
		return fmt.Errorf("error: この複製では%sでビルドできません。swift testを使ってください", command[0])
	}
	// 接続は閉じずに、このプロセスの終わりに任せる。connectionをほかのプロセスに渡すと、この接続の読み取りもブロッキングになり、読んでいる間に呼んだCloseは戻らない。
	stream, err := net.Dial("unix", socket)
	if err != nil {
		return fmt.Errorf("error: ビルドを頼む処理（test-dispatch serve）に届きません: %w", err)
	}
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
	// このMacで走らせる間は、コマンドが止まるまで接続を残し、外の処理に枠を持たせておく。
	connection, err := stream.(*net.UnixConn).File()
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
				return runHere(conn, here, connection)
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

// runHere は、外の処理が枠を持っている間に、このMacで走らせる。外の処理が終わりを伝えてくるか、いなくなったら止める。
func runHere(conn *remotejob.Conn, cmd *exec.Cmd, connection *os.File) error {
	cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
	ctx, stop := tool.SignalContext(context.Background())
	defer stop()
	ctx, cancel := context.WithCancelCause(ctx)
	defer cancel(nil)
	go func() {
		for {
			kind, payload, err := conn.Receive()
			if err != nil {
				cancel(tool.ExitCode(1))
				return
			}
			var event remotejob.Event
			if kind == remotejob.KindStderr {
				_, _ = os.Stderr.Write(payload)
			} else if json.Unmarshal(payload, &event) == nil && event.Name == remotejob.EventDone {
				cancel(tool.ExitCode(event.Code))
				return
			}
		}
	}()
	return localrun.Wait(ctx, cmd, []string{localrun.Mode}, connection)
}
