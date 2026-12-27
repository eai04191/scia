package testdispatch

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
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
	if o.Since.IsZero() {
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
		fmt.Fprintln(d.stderr, "頼んだあとに作業ツリーが変わったので、今の中身で走らせます")
	}
	return true, j.local()
}
func (d *dispatcher) run(name string, args ...string) error {
	return tool.WaitContext(d.ctx, command(name, args...))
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
	err := tool.WaitContext(d.ctx, cmd)
	logErr := steptime.Record(name, start, tool.Code(err), time.Now().Unix())
	if err != nil {
		return err
	}
	return logErr
}

// checkLocally は、make check、make test、make check-testを、このMacで走らせる。
func (d *dispatcher) checkLocally(target string) error {
	if target == "check" {
		fmt.Println("make check を手元で走らせます")
		return d.step("check", command("make", "--no-print-directory", "check-here"))
	}
	if target == "check-test" {
		if err := d.step("build", command("make", "--no-print-directory", "build")); err != nil {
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
	return d.step(target, command("make", "--no-print-directory", target+"-here", "SIM="+sim))
}
