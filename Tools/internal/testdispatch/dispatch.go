package testdispatch

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"scia.tools/internal/steptime"
	"scia.tools/internal/tool"
	"strconv"
	"strings"
	"syscall"
	"time"
)

const usage = `使い方: Tools/run test-dispatch dispatch <check|test|check-test> '<SIM>' '<ONLY>' [front]
        Tools/run test-dispatch remote <check|test|check-test>
        Tools/run test-dispatch remote test-core [--filter <正規表現>]...`

// SciaCoreのテストだけを走らせるターゲット。手元の枠には回さないので、remoteだけが受け付ける。
const coreTarget = "test-core"

type dispatcher struct {
	ctx                     context.Context
	target, front, testArgs string
	queued                  int64
}

func validTarget(mode, target string) error {
	switch target {
	case "check", "test", "check-test":
		return nil
	case coreTarget:
		if mode == "remote" {
			return nil
		}
	}
	return fmt.Errorf("error: 走らせられないターゲットです: %s\n%s", target, usage)
}

// test-coreに付けた--filterを、シェルの引用符を付けて、swift testに足す引数にする。
// 1つの正規表現につなぐと、(?i)のような指定がほかの--filterにも効くので、別々に渡す。
func parseTestArgs(target string, args []string) (string, error) {
	if target != coreTarget && len(args) > 0 {
		return "", fmt.Errorf("error: %sは絞り込めません: %s\n%s", target, strings.Join(args, " "), usage)
	}
	var testArgs []string
	flags := flag.NewFlagSet(coreTarget, flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	flags.Func("filter", "", func(value string) error {
		testArgs = append(testArgs, "--filter", quote(value))
		return nil
	})
	if err := flags.Parse(args); err != nil {
		return "", fmt.Errorf("error: %w\n%s", err, usage)
	}
	if flags.NArg() > 0 {
		return "", fmt.Errorf("error: テストの名前は--filterで渡してください: %s\n%s", flags.Arg(0), usage)
	}
	return strings.Join(testArgs, " "), nil
}
func commonDir() (string, error) {
	data, err := tool.Output("git", "rev-parse", "--path-format=absolute", "--git-common-dir")
	return strings.TrimSpace(string(data)), err
}
func (d dispatcher) run(name string, args ...string) error {
	cmd := exec.Command(name, args...)
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return tool.WaitContext(d.ctx, cmd)
}
func (d dispatcher) step(name string, cmd *exec.Cmd) error {
	start := time.Now().Unix()
	err := tool.WaitContext(d.ctx, cmd)
	logErr := steptime.Record(name, start, tool.Code(err), time.Now().Unix())
	if err != nil {
		return err
	}
	return logErr
}
func command(name string, args ...string) *exec.Cmd {
	cmd := exec.Command(name, args...)
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return cmd
}
func (d dispatcher) local() error {
	if d.target == "check" {
		fmt.Println("make check を手元で走らせます")
		return d.step("check", command("make", "--no-print-directory", "check-here"))
	}
	if d.target == "check-test" {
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
	fmt.Printf("make %s を %s で走らせます\n", d.target, sim)
	return d.step(d.target, command("make", "--no-print-directory", d.target+"-here", "SIM="+sim))
}
func ticket(ctx context.Context, waiting string, front bool) (string, error) {
	seq := 0
	if !front {
		lock, err := tool.Lock(ctx, filepath.Join(waiting, ".lock"), -1)
		if err != nil {
			return "", err
		}
		defer lock.Close()
		data, err := os.ReadFile(filepath.Join(waiting, ".seq"))
		if err == nil {
			seq, err = strconv.Atoi(strings.TrimSpace(string(data)))
		}
		if err != nil && !os.IsNotExist(err) {
			return "", err
		}
		seq++
		if err := os.WriteFile(filepath.Join(waiting, ".seq"), []byte(fmt.Sprintln(seq)), 0644); err != nil {
			return "", err
		}
	}
	return filepath.Join(waiting, fmt.Sprintf("%010d-%d", seq, os.Getpid())), nil
}
func firstTicket(waiting string) (string, error) {
	entries, err := os.ReadDir(waiting)
	if err != nil {
		return "", err
	}
	for _, e := range entries {
		name := e.Name()
		if strings.HasPrefix(name, ".") {
			continue
		}
		pid := name[strings.LastIndex(name, "-")+1:]
		path := filepath.Join(waiting, name)
		out, err := exec.Command("ps", "-p", pid, "-o", "command=").Output()
		if err == nil && strings.Contains(string(out), "test-dispatch") {
			return path, nil
		}
		if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
			return "", err
		}
	}
	return "", nil
}
func (d dispatcher) dispatch(sim, only string) error {
	if d.target != "test" {
		if err := d.run("make", "--no-print-directory", "check-settings-compat"); err != nil {
			return err
		}
	}
	if sim+only != "" {
		return d.run("make", "--no-print-directory", d.target+"-here")
	}
	common, err := commonDir()
	if err != nil {
		return err
	}
	slots := filepath.Join(common, "scia-test-slots")
	waiting := filepath.Join(slots, "waiting")
	if err := os.MkdirAll(waiting, 0755); err != nil {
		return err
	}
	path, err := ticket(d.ctx, waiting, d.front != "")
	if err != nil {
		return err
	}
	defer os.Remove(path)
	d.queued = time.Now().Unix()
	quiet, shown, localOnly := false, false, false
	for {
		if d.ctx.Err() != nil {
			return context.Cause(d.ctx)
		}
		if err := os.WriteFile(path, nil, 0644); err != nil {
			return err
		}
		first, err := firstTicket(waiting)
		if err != nil {
			return err
		}
		if first == path {
			if !localOnly {
				err := d.remote(path, quiet)
				code := tool.Code(err)
				if code != 69 && code != 75 {
					return err
				}
				quiet = true
				if _, err := os.Stat(path); os.IsNotExist(err) {
					localOnly = true
				}
			}
			for i := 1; i <= 2; i++ {
				lock, err := tool.Lock(d.ctx, filepath.Join(slots, fmt.Sprintf("local-%d.lock", i)), 0)
				if tool.Code(err) == 75 {
					continue
				}
				if err != nil {
					return err
				}
				defer lock.Close()
				if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
					return err
				}
				if err := steptime.Append(os.Getenv("SCIA_STEP_LOG"), fmt.Sprintf("place\tlocal-%d\n", i)); err != nil {
					return err
				}
				if err := steptime.Record("wait-slot", d.queued, 0, time.Now().Unix()); err != nil {
					return err
				}
				return d.local()
			}
		}
		if !shown {
			fmt.Fprintln(os.Stderr, "別のMacと手元の枠が空くのを待ちます")
			shown = true
		}
		timer := time.NewTimer(5 * time.Second)
		select {
		case <-d.ctx.Done():
			timer.Stop()
			return context.Cause(d.ctx)
		case <-timer.C:
		}
	}
}
func Run(args []string) error {
	if len(args) < 2 {
		return errors.New(usage)
	}
	if err := validTarget(args[0], args[1]); err != nil {
		return err
	}
	ctx, cancel := context.WithCancelCause(context.Background())
	defer cancel(nil)
	signals := make(chan os.Signal, 4)
	signal.Notify(signals, syscall.SIGHUP, syscall.SIGINT, syscall.SIGTERM)
	defer signal.Stop(signals)
	go func() {
		select {
		case s := <-signals:
			cancel(tool.ExitCode(128 + int(s.(syscall.Signal))))
		case <-ctx.Done():
		}
	}()
	d := dispatcher{ctx: ctx, target: args[1]}
	switch args[0] {
	case "remote":
		testArgs, err := parseTestArgs(d.target, args[2:])
		if err != nil {
			return err
		}
		d.testArgs = testArgs
		d.front = os.Getenv("SCIA_REMOTE_COPY")
		if v := os.Getenv("SCIA_SLOT_QUEUED_AT"); v != "" {
			n, err := strconv.ParseInt(v, 10, 64)
			if err != nil {
				return err
			}
			d.queued = n
		}
		err = d.remote(os.Getenv("SCIA_REMOTE_TICKET"), os.Getenv("SCIA_REMOTE_QUIET") != "")
		if code := tool.Code(err); d.target == coreTarget && (code == 69 || code == 75) {
			fmt.Fprintf(os.Stderr, "error: テストの結果は出ていません（終了コード%d）。手元では走らせません\n", code)
		}
		return err
	case "dispatch":
		sim, only := "", ""
		if len(args) > 2 {
			sim = args[2]
		}
		if len(args) > 3 {
			only = args[3]
		}
		if len(args) > 4 {
			d.front = args[4]
		}
		return d.dispatch(sim, only)
	default:
		return errors.New(usage)
	}
}
