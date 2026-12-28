// Package localrun は、別のMacに届かないときに、このMacの枠を取って走らせるコマンドを見張る。頼んだ側が強制終了しても、テストが固まっても、コマンドと枠のどちらかだけが残らないようにする。
package localrun

import (
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"scia.tools/internal/testwatch"
	"scia.tools/internal/tool"
	"syscall"
	"time"
)

// Mode は、Watchを呼ぶために、同じ実行ファイルに渡す名前。
const Mode = "watch-local"

// Watchが、起動した側から受け取るファイル
const (
	callerAlive = 3
	kept        = 4
)

// Wait は、cmdを走らせて終わりを待つ。間に、Watchを呼ぶ自分の実行ファイルを、argvの引数で起動する。keepは、cmdが終わるまで持っておくもの（枠のロック、頼んだ先への接続）。
func Wait(ctx context.Context, cmd *exec.Cmd, argv []string, keep *os.File) error {
	if cmd.Err != nil {
		return cmd.Err
	}
	self, err := os.Executable()
	if err != nil {
		return err
	}
	alive, caller, err := os.Pipe()
	if err != nil {
		return err
	}
	defer alive.Close()
	defer caller.Close()
	return tool.WaitContext(ctx, &exec.Cmd{
		Path: self, Args: append(append(argv, cmd.Path), cmd.Args[1:]...), Dir: cmd.Dir, Env: cmd.Env,
		Stdin: cmd.Stdin, Stdout: cmd.Stdout, Stderr: cmd.Stderr, ExtraFiles: []*os.File{alive, keep},
	})
}

// Watch は、渡されたコマンドを走らせる。起動した側がいなくなるか、テストが固まったら止める。
func Watch(command []string) error {
	// コマンドから起動されたものが先に渡されたファイルを持ち続けると、枠が空かない。
	syscall.CloseOnExec(callerAlive)
	syscall.CloseOnExec(kept)
	ctx, cancel := context.WithCancelCause(context.Background())
	defer cancel(nil)
	go func() {
		_, _ = io.Copy(io.Discard, os.NewFile(callerAlive, "caller"))
		cancel(tool.ExitCode(1))
	}()
	cmd := exec.Command(command[0], command[1:]...)
	cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()
	running, finish := context.WithCancel(context.Background())
	stopped := make(chan struct{})
	go func() {
		defer close(stopped)
		stopHungTests(running, testwatch.StallLimit, ticker.C)
	}()
	err := tool.WaitSignals(ctx, cmd)
	finish()
	<-stopped
	return err
}

// stopHungTests は、固まったテストのプロセスを止める。コマンドが終わってctxが終わったら、残っているものも止めてから戻る。
func stopHungTests(ctx context.Context, limit time.Duration, ticks <-chan time.Time) {
	stall := testwatch.Stall{}
	for {
		select {
		case <-ctx.Done():
			stall.Stop()
			return
		case now := <-ticks:
			if stall.Exceeds(limit, now) {
				fmt.Fprintf(os.Stderr, "テストを動かすプロセスが%d分たっても終わらないので、固まったとみなして止めます\n", int(limit.Minutes()))
				stall.Stop()
			}
		}
	}
}
