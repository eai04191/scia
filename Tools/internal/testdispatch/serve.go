package testdispatch

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/buildcommand"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"sync"
	"time"
)

var errAskerGone = errors.New("頼んだ側がいなくなりました")

// serve は、sandboxの中で走るCodexが複製の中で呼んだswiftを、sandboxの外で受けて別のMacで走らせる。渡されたフォルダーに、差し替えるコマンドと、依頼を受けるソケットを置き、Codexが走る間ずっと動かしておく。
// 複製の中身も、届いた依頼も信用しない。複製のファイルは、複製の外を読めないsandboxの中のgitで読んで送り、書き換わったファイルは、頼んだ側に差分を渡してsandboxの中で反映させる。
func (d *dispatcher) serve(args []string) error {
	if len(args) != 2 {
		return errors.New(usage)
	}
	p, err := newPlace(args[0], "")
	if err != nil {
		return err
	}
	if d.usesRemote() {
		if d.worker, err = findWorker(d.ctx); err != nil {
			return err
		}
	}
	if err := agentshim.Install(d.ctx, tool.Path("Tools"), filepath.Join(args[1], agentshim.CommandsName), agentshim.ProofCommands); err != nil {
		return err
	}
	listener, err := net.Listen("unix", filepath.Join(args[1], agentshim.SocketName))
	if err != nil {
		return err
	}
	defer listener.Close()
	defer context.AfterFunc(d.ctx, func() { listener.Close() })()
	// 起動したスクリプトが強制終了しても、待ち続けない。
	parent := os.Getppid()
	go func() {
		for os.Getppid() == parent {
			time.Sleep(time.Second)
		}
		listener.Close()
	}()
	var answers sync.WaitGroup
	defer answers.Wait()
	for {
		stream, err := listener.Accept()
		if d.ctx.Err() != nil {
			return context.Cause(d.ctx)
		}
		if err != nil {
			return err
		}
		answers.Go(func() { d.answer(p.cwd, stream) })
	}
}

// answer は、1つの依頼を走らせて、結果を返す。
func (d *dispatcher) answer(root string, stream net.Conn) {
	defer stream.Close()
	conn := remotejob.NewConn(stream, stream)
	var ask remotejob.Request
	if kind, payload, err := conn.Receive(); err != nil || kind != remotejob.KindRequest || json.Unmarshal(payload, &ask) != nil {
		return
	}
	ctx, cancel := context.WithCancelCause(d.ctx)
	defer cancel(nil)
	gone := make(chan struct{})
	go func() {
		defer close(gone)
		for {
			if _, _, err := conn.Receive(); err != nil {
				cancel(errAskerGone)
				return
			}
		}
	}()
	own := *d
	own.ctx, own.stdout, own.stderr = ctx, conn.Writer(remotejob.KindStdout), conn.Writer(remotejob.KindStderr)
	err := own.runProof(root, ask, conn, gone)
	if !silent(err) {
		fmt.Fprintln(own.stderr, err)
	}
	_ = conn.SendJSON(remotejob.KindEvent, remotejob.Event{Name: remotejob.EventDone, Code: tool.Code(err)})
}

// runProof は、複製の中で呼ばれたswiftを、短いものとして順番に並べて走らせる。goneは、頼んだ側がいなくなると閉じる。
func (d *dispatcher) runProof(root string, ask remotejob.Request, conn *remotejob.Conn, gone <-chan struct{}) error {
	if len(ask.Command) == 0 || ask.Command[0] != "swift" || !buildcommand.Compiles("swift", ask.Command[1:]) {
		return errors.New("error: 別のMacで走らせられるのは、swiftのbuild、test、runだけです")
	}
	j, err := d.commandJob(ask.Command)
	if err != nil {
		return err
	}
	defer j.close()
	cwd := j.directory
	if !filepath.IsAbs(cwd) {
		cwd = filepath.Join(root, ask.Dir, cwd)
	}
	if cwd, err = filepath.EvalSymlinks(cwd); err != nil {
		return err
	}
	j.place = place{cwd: cwd, root: root, untrusted: true}
	j.request.Proof, j.request.Env, j.request.Merged = true, ask.Env, ask.Merged
	j.apply = func(patch []byte) error {
		_, err := conn.Writer(remotejob.KindPatch).Write(patch)
		return err
	}
	// 別のMacで走らせられないときも、複製のコードをsandboxの外では走らせない。枠だけを取り、頼んだ側にsandboxの中で走らせる。
	j.local = func(d *dispatcher) error {
		if err := conn.SendJSON(remotejob.KindEvent, remotejob.Event{Name: remotejob.EventLocal}); err != nil {
			return err
		}
		select {
		case <-gone:
			return nil
		case <-d.ctx.Done():
		}
		// 頼んだ側が止め終えて接続を閉じるまで、枠を返さない。
		err := context.Cause(d.ctx)
		_ = conn.SendJSON(remotejob.KindEvent, remotejob.Event{Name: remotejob.EventDone, Code: tool.Code(err)})
		select {
		case <-gone:
		case <-time.After(2 * time.Minute):
		}
		return err
	}
	if !d.configured {
		return j.local(d)
	}
	if err := d.prepare(j); err != nil {
		return err
	}
	return d.submit(j)
}
