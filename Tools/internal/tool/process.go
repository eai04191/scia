package tool

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"os/signal"
	"syscall"
	"time"
)

func Code(err error) int {
	if err == nil {
		return 0
	}
	var code ExitCode
	if errors.As(err, &code) {
		return int(code)
	}
	var exit *exec.ExitError
	if errors.As(err, &exit) {
		if status, ok := exit.Sys().(syscall.WaitStatus); ok && status.Signaled() {
			return 128 + int(status.Signal())
		}
		return exit.ExitCode()
	}
	return 1
}

// 終わるよう伝えてから、強制終了するまでの間。makeやxcodebuildが、起動したものを止めて片付けるのを待つ
var killDelay = time.Minute

// 子だけでなくmakeが起動した孫にも終了を伝え、後片付けが終わるまで待つ。
func Wait(cmd *exec.Cmd) error { return WaitSignals(context.Background(), cmd) }

// SignalContext は、このプロセスに終わるよう伝えるシグナルが届くと終わるctxを返す。
func SignalContext(parent context.Context) (context.Context, func()) {
	signals := make(chan os.Signal, 4)
	signal.Notify(signals, syscall.SIGHUP, syscall.SIGINT, syscall.SIGTERM)
	ctx, cancel := context.WithCancelCause(parent)
	go func() {
		select {
		case s := <-signals:
			cancel(ExitCode(128 + int(s.(syscall.Signal))))
		case <-ctx.Done():
		}
	}()
	return ctx, func() {
		signal.Stop(signals)
		cancel(nil)
	}
}

// WaitSignals は、WaitContextに加えて、このプロセスが受けたシグナルでもcmdを止める。
func WaitSignals(ctx context.Context, cmd *exec.Cmd) error {
	ctx, stop := SignalContext(ctx)
	defer stop()
	return WaitContext(ctx, cmd)
}

// WaitContext は、cmdを走らせて終わりを待つ。ctxが終わったら、cmdから起動されたプロセスをすべて止める。ロックを持つ呼び出し元が、孫の後片付けより先にロックを返さないよう、止め終わってから戻る。
func WaitContext(ctx context.Context, cmd *exec.Cmd) error {
	if err := ctx.Err(); err != nil {
		return context.Cause(ctx)
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	if err := cmd.Start(); err != nil {
		return err
	}
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	var started []Process
	select {
	case err := <-done:
		if ctx.Err() == nil {
			return err
		}
	case <-ctx.Done():
		// swift testは、テストを動かすプロセスを別のプロセスグループで起動する。親が終わるとたどれなくなるので、止める前に控える。
		started = Descendants(cmd.Process.Pid)
		_ = syscall.Kill(-cmd.Process.Pid, syscall.SIGTERM)
		kill := time.AfterFunc(killDelay, func() { _ = syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL) })
		defer kill.Stop()
		<-done
	}
	_ = syscall.Kill(-cmd.Process.Pid, syscall.SIGTERM)
	for syscall.Kill(-cmd.Process.Pid, 0) == nil {
		time.Sleep(20 * time.Millisecond)
	}
	Kill(started)
	return context.Cause(ctx)
}
func Exec(name string, args ...string) error {
	path, err := exec.LookPath(name)
	if err != nil {
		return err
	}
	return syscall.Exec(path, append([]string{name}, args...), os.Environ())
}
