package testdispatch

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/corereport"
	"scia.tools/internal/localrun"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/steptime"
	"scia.tools/internal/tool"
	"strings"
	"syscall"
	"time"
)

const (
	// このMacの枠の数。mainを取り込んでいないbranchの入口も、同じロックを使う
	localSlots = 2
	// 別のMacにつながらなくなってから、このMacで走らせるまでの間。つながり直すのを待つ
	patience = time.Minute
	// 届かないと分かっている間、次に試すまでの間
	retryInterval = 15 * time.Second
	// 1つの依頼を、別のMacで走らせている途中で接続が切れたとき、最初から走らせ直すのをやめる回数
	maximumLosses = 3
)

func detached() *syscall.SysProcAttr { return &syscall.SysProcAttr{Setpgid: true} }

// reachability は、別のMacに届いているかの記録。同じ.gitを使うどの入口も、同じ記録を見る。
type reachability struct{ path string }

type outage struct {
	// 最後に届いたあと、初めてつながらなかった時刻と、最後につながらなかった時刻
	Since time.Time `json:"since"`
	Last  time.Time `json:"last"`
}

func (r reachability) outage() outage {
	var o outage
	if data, err := os.ReadFile(r.path); err == nil {
		_ = json.Unmarshal(data, &o)
	}
	return o
}
func (r reachability) reached() error {
	if err := os.Remove(r.path); err != nil && !os.IsNotExist(err) {
		return err
	}
	return nil
}
func (r reachability) failed(now time.Time) (outage, error) {
	o := r.outage()
	// 1分より前に試したきりの記録からは、その間も届いていなかったかが分からない。
	if o.Since.IsZero() || !o.gaveUp(o.Last) && now.Sub(o.Last) >= patience {
		o.Since = now
	}
	o.Last = now
	data, err := json.Marshal(o)
	if err != nil {
		return o, err
	}
	return o, os.WriteFile(r.path, data, 0644)
}

// gaveUp は、つながり直すのを待たずに、このMacで走らせてよいか。
func (o outage) gaveUp(now time.Time) bool {
	return !o.Since.IsZero() && now.Sub(o.Since) >= patience
}

// takeLocalSlot は、空いているこのMacの枠を取る。空いていなければnilを返す。
func (d *dispatcher) takeLocalSlot() (*os.File, int, error) {
	for i := 1; i <= localSlots; i++ {
		lock, err := tool.Lock(d.ctx, filepath.Join(d.slots, fmt.Sprintf("local-%d.lock", i)), 0)
		if tool.Code(err) == 75 {
			continue
		}
		return lock, i, err
	}
	return nil, 0, nil
}

// tryLocally は、このMacの枠が空いていれば、そこで走らせる。走らせたかを返す。
func (d *dispatcher) tryLocally(j *job, reason string) (bool, error) {
	lock, number, err := d.takeLocalSlot()
	if err != nil || lock == nil {
		return false, err
	}
	defer lock.Close()
	j.notice.Stop()
	if err := j.ticket.leave(); err != nil {
		return true, err
	}
	if reason != "" {
		fmt.Fprintf(d.stderr, "%sので、このMacで走らせます\n", reason)
	}
	if err := steptime.Append(os.Getenv("SCIA_STEP_LOG"), fmt.Sprintf("place\tlocal-%d\n", number)); err != nil {
		return true, err
	}
	if err := steptime.Record("wait-slot", j.queued.Unix(), 0, time.Now().Unix()); err != nil {
		return true, err
	}
	if tree, err := j.snapshot.currentTree(); err == nil && tree != j.snapshot.tree {
		if j.given {
			// 頼まれたときの中身は、このMacではコンパイルできない。
			return true, errors.New("error: コマンドを始めたあとに作業ツリーが変わったので、このMacでは続けられません。もう一度走らせてください")
		}
		fmt.Fprintln(d.stderr, "頼んだあとに作業ツリーが変わったので、今の中身で走らせます")
	}
	if err := j.forgetTestFiles(); err != nil {
		return true, err
	}
	// remote-buildの中で呼ばれたときも、中のxcodebuildにこの枠を持ったまま次の枠を待たせず、今の中身を確かめた記録を付けさせる。
	if _, _, err := leaveRoute(); err != nil {
		return true, err
	}
	own := *d
	own.slot = lock
	return true, own.runHere(j)
}

// runHere は、このMacの枠を取った依頼を走らせる。
func (d *dispatcher) runHere(j *job) error {
	if len(j.request.Products) == 0 {
		return d.runLimited(j)
	}
	// 走らせている間に届いた、あとに頼んだビルドの結果は、終わってから置く。
	unlock, err := d.lockProducts(j)
	if err != nil {
		return err
	}
	defer unlock()
	started := time.Now()
	if !j.given {
		// 走らせるのは、頼まれたときの中身ではなく、今の中身。
		j.requested = started
	}
	err = d.runLimited(j)
	if dated := j.dateProducts(started, err == nil); err == nil {
		err = dated
	}
	return err
}

// runLimited は、このMacの枠を取った依頼を、別のMacと同じ時間の上限を付けて走らせる。
func (d *dispatcher) runLimited(j *job) error {
	ctx, cancel := context.WithCancelCause(d.ctx)
	defer cancel(nil)
	limit := time.AfterFunc(j.request.Limit, func() {
		fmt.Fprintf(d.stderr, "時間の上限（%d分）を超えたので止めます\n", int(j.request.Limit.Minutes()))
		cancel(tool.ExitCode(remotejob.ExitTimeout))
	})
	defer limit.Stop()
	own := *d
	own.ctx = ctx
	err := j.local(&own)
	if ctx.Err() != nil {
		return context.Cause(ctx)
	}
	return err
}
func (d *dispatcher) run(name string, args ...string) error {
	return d.wait(command(name, args...))
}

// wait は、cmdを走らせて終わりを待つ。このMacの枠を取っている間は、枠のロックをcmdにも持たせる。
func (d *dispatcher) wait(cmd *exec.Cmd) error {
	if d.slot == nil {
		return tool.WaitContext(d.ctx, cmd)
	}
	return localrun.Wait(d.ctx, cmd, []string{agentshim.EntryName, localrun.Mode}, d.slot)
}
func command(name string, args ...string) *exec.Cmd {
	cmd := exec.Command(name, args...)
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return cmd
}
func (d *dispatcher) step(name string, cmd *exec.Cmd) error {
	start := time.Now().Unix()
	err := d.wait(cmd)
	logErr := steptime.Record(name, start, tool.Code(err), time.Now().Unix())
	if err != nil {
		return err
	}
	return logErr
}

// runLocally は、頼まれたコマンドを、頼まれた場所で走らせる。
func (d *dispatcher) runLocally(j *job, stdout, stderr io.Writer) error {
	cmd := exec.Command(j.request.Command[0], j.request.Command[1:]...)
	cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, stdout, stderr
	cmd.Dir = filepath.Join(j.snapshot.root, j.request.Dir)
	cmd.Env = append(os.Environ(), j.request.Env...)
	return d.wait(cmd)
}

// testCoreLocally は、SciaCoreのテストをこのMacで走らせ、別のMacで走らせたときと同じ形で結果を出す。
func (d *dispatcher) testCoreLocally(j *job) error {
	dir := filepath.Join(j.snapshot.root, "DerivedData/test-logs")
	if err := os.MkdirAll(dir, 0755); err != nil {
		return err
	}
	log, err := os.CreateTemp(dir, "core-*.log")
	if err != nil {
		return err
	}
	defer log.Close()
	err = d.runLocally(j, log, log)
	if d.ctx.Err() != nil {
		return err
	}
	data, readErr := os.ReadFile(log.Name())
	if readErr != nil {
		return readErr
	}
	report, code := corereport.Read(string(data), j.snapshot.root, tool.Code(err))
	fmt.Fprint(d.stdout, report)
	if code == 0 {
		return os.Remove(log.Name())
	}
	fmt.Fprintf(d.stderr, "出力の全文は%sにあります\n", log.Name())
	return tool.ExitCode(code)
}

// checkLocally は、make check、make test、make check-testを、このMacで走らせる。argumentsは、makeに足して渡すオプションと変数。
func (d *dispatcher) checkLocally(target string, arguments ...string) error {
	if target == "check" {
		fmt.Println("make check を手元で走らせます")
		return d.step("check", command("make", "--no-print-directory", "check-here"))
	}
	if target == "check-test" {
		// 続くcheck-test-hereは、コンパイルキャッシュを使わない。ここで使うと、続きで全部コンパイルし直しになる。
		if err := d.step("build", command("make", "--no-print-directory", "build", "COMPILATION_CACHE=NO")); err != nil {
			return err
		}
	}
	data, _ := exec.Command("Tools/run", "sim", "leased", "--numbered").Output()
	held := strings.TrimSpace(string(data))
	borrowed := held == ""
	defer func() {
		if borrowed {
			cmd := exec.Command("Tools/run", "sim", "release", "--numbered")
			cmd.Stderr = os.Stderr
			_ = tool.WaitContext(context.Background(), cmd)
		}
	}()
	var acquired strings.Builder
	cmd := command("Tools/run", "sim", "acquire", "--wait", "0")
	cmd.Stdout = &acquired
	if err := d.step("sim-acquire", cmd); err != nil {
		fmt.Fprintln(os.Stderr, "error: make test の端末を借りられませんでした")
		return err
	}
	lines := strings.Split(strings.TrimSpace(acquired.String()), "\n")
	lent := lines[len(lines)-1]
	split := strings.LastIndex(lent, " ")
	if split < 0 {
		return fmt.Errorf("invalid simulator lease: %q", lent)
	}
	sim, state := lent[:split], lent[split+1:]
	if sim != held {
		held = ""
		borrowed = true
	}
	if held == "" && state != "ready" {
		if err := d.step("sim-reset", command("Tools/run", "sim", "reset", sim)); err != nil {
			fmt.Fprintf(os.Stderr, "error: %s の設定を戻せませんでした\n", sim)
			return err
		}
	}
	fmt.Printf("make %s を %s で走らせます\n", target, sim)
	return d.step(target, command("make", append([]string{"--no-print-directory", target + "-here", "SIM=" + sim}, arguments...)...))
}
