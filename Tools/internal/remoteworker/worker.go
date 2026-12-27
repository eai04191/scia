package remoteworker

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"regexp"
	"scia.tools/internal/simcache"
	"scia.tools/internal/steptime"
	"scia.tools/internal/testwatch"
	"scia.tools/internal/tool"
	"strconv"
	"strings"
	"syscall"
	"time"
)

const paused = "/Users/Shared/scia-runner-paused"

type worker struct {
	ctx                                                                                context.Context
	target, tree, id, team, branch, commit, copyName, testArgs, home, work, steps, log string
	// 使う端末。SciaCoreのテストだけの回では空
	sim     string
	slot    int
	down    bool
	started time.Time
	// SciaCoreのテストだけの回で、テストを動かすプロセスを固まったとみなす長さ
	stallLimit time.Duration
}

func exists(path string) bool { _, err := os.Stat(path); return err == nil }
func (w *worker) base(parts ...string) string {
	return filepath.Join(append([]string{w.home, "scia"}, parts...)...)
}
func run(ctx context.Context, name string, args ...string) error {
	cmd := exec.Command(name, args...)
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return tool.WaitContext(ctx, cmd)
}
func limited(ctx context.Context, limit time.Duration, name string, args ...string) error {
	ctx, cancel := context.WithTimeout(ctx, limit)
	defer cancel()
	return run(ctx, name, args...)
}
func refused() error {
	if exists(paused) {
		fmt.Fprintln(os.Stderr, "テストを任せるMacは貸し出しを止めています")
		return tool.ExitCode(75)
	}
	data, err := exec.Command("pmset", "-g", "batt").Output()
	if err != nil || !strings.Contains(string(data), "AC Power") {
		fmt.Fprintln(os.Stderr, "テストを任せるMacは電源につながっていません")
		return tool.ExitCode(75)
	}
	return nil
}
func (w *worker) takeSlot(sims []string) (*os.File, error) {
	for i, sim := range sims {
		lock, err := tool.Lock(w.ctx, w.base(fmt.Sprintf("slot-%d.lock", i+1)), 0)
		if tool.Code(err) == 75 {
			continue
		}
		if err != nil {
			return nil, err
		}
		w.slot = i + 1
		if w.target != coreTarget {
			w.sim = sim
		}
		return lock, nil
	}
	fmt.Fprintln(os.Stderr, "テストを任せるMacの組はすべてふさがっています")
	return nil, tool.ExitCode(75)
}
func (w *worker) prepare() error {
	incoming, err := os.MkdirTemp(w.base(), "incoming.")
	if err != nil {
		return err
	}
	defer os.RemoveAll(incoming)
	if err := os.MkdirAll(w.work, 0755); err != nil {
		return err
	}
	start := time.Now().Unix()
	if err := run(w.ctx, "tar", "-x", "-C", incoming); err != nil {
		return err
	}
	if err := run(w.ctx, "rsync", "-rlcp", "--delete", "--exclude-from="+filepath.Join(incoming, ".gitignore"), "--exclude=.git", incoming+"/", w.work+"/"); err != nil {
		return err
	}
	if err := os.Chdir(w.work); err != nil {
		return err
	}
	w.steps = w.base("logs", w.id+".steps")
	if err := os.Setenv("SCIA_STEP_LOG", w.steps); err != nil {
		return err
	}
	if err := os.Setenv("SCIA_TOOLS_ROOT", w.work); err != nil {
		return err
	}
	if err := steptime.Record("transfer", start, 0, time.Now().Unix()); err != nil {
		return err
	}
	if w.team != "" {
		if err := os.WriteFile("Config/Local.xcconfig", []byte("DEVELOPMENT_TEAM = "+w.team+"\n"), 0644); err != nil {
			return err
		}
	} else if err := os.Remove("Config/Local.xcconfig"); err != nil && !os.IsNotExist(err) {
		return err
	}
	if w.copyName == "queue" {
		if err := os.WriteFile("Config/CacheLocal.xcconfig", []byte("COMPILATION_CACHE_ENABLE_CACHING[config=Debug] = NO\n"), 0644); err != nil {
			return err
		}
	}
	if !exists(".git") {
		if err := run(w.ctx, "git", "init", "-q", "-b", "job"); err != nil {
			return err
		}
	}
	if err := run(w.ctx, "git", "add", "-A"); err != nil {
		return err
	}
	data, err := tool.Output("git", "write-tree")
	if err != nil {
		return err
	}
	got := strings.TrimSpace(string(data))
	if got != w.tree {
		return fmt.Errorf("error: 受け取った中身のtreeが違います: %s != %s", got, w.tree)
	}
	return run(w.ctx, "git", "-c", "user.name=runner", "-c", "user.email=runner@localhost", "commit", "-q", "--allow-empty", "-m", "job "+w.tree)
}
func (w *worker) unlockKeychain() error {
	if err := limited(w.ctx, 15*time.Second, "security", "unlock-keychain", "-p", "", "login.keychain"); err != nil {
		return fmt.Errorf("error: キーチェーンを開けません: %w", err)
	}
	return nil
}
func (w *worker) boot() error {
	start := time.Now().Unix()
	ctx, cancel := context.WithTimeout(w.ctx, 150*time.Second)
	defer cancel()
	cmd := exec.Command("xcrun", "simctl", "bootstatus", w.sim, "-b")
	cmd.Stderr = os.Stderr
	if err := tool.WaitContext(ctx, cmd); err != nil {
		return fmt.Errorf("error: %s を起動できません: %w", w.sim, err)
	}
	return steptime.Record("sim-boot", start, 0, time.Now().Unix())
}
func (w *worker) shutdown() {
	if w.sim == "" {
		return
	}
	_ = limited(context.Background(), 40*time.Second, "xcrun", "simctl", "shutdown", w.sim)
	w.down = true
}
func (w *worker) check() (int, bool, error) {
	w.log = w.base("logs", w.tree+"."+w.target+"."+w.id+".log")
	log, err := os.Create(w.log)
	if err != nil {
		return 1, false, err
	}
	defer log.Close()
	ctx, cancel := context.WithCancelCause(w.ctx)
	defer cancel(nil)
	variable := "SIM=" + w.sim
	if w.target == coreTarget {
		// makeは変数の値の$を展開する。
		variable = "CORE_TEST_ARGS=" + strings.ReplaceAll(w.testArgs, "$", "$$")
	}
	cmd := exec.Command("caffeinate", "-i", "make", w.target+"-here", variable)
	cmd.Stdout = log
	cmd.Stderr = log
	cmd.Env = append(os.Environ(), "SCIA_GIT_BRANCH="+w.branch, "SCIA_GIT_COMMIT="+w.commit)
	start := time.Now().Unix()
	done := make(chan error, 1)
	go func() { done <- tool.WaitContext(ctx, cmd) }()
	ticker := time.NewTicker(3 * time.Second)
	defer ticker.Stop()
	stopped := false
	stall := testwatch.Stall{}
	for {
		select {
		case err := <-done:
			code := tool.Code(err)
			if recordErr := steptime.Record(w.target, start, code, time.Now().Unix()); recordErr != nil {
				return code, stopped, recordErr
			}
			if stopped || w.ctx.Err() != nil {
				testwatch.StopTests(w.work)
				w.shutdown()
			}
			return code, stopped, nil
		case <-ticker.C:
			if exists(paused) {
				stopped = true
				cancel(tool.ExitCode(143))
			}
			if w.target == coreTarget && stall.Exceeds(w.stallLimit, w.work, time.Now()) {
				fmt.Printf("テストを動かすプロセスが%d秒たっても終わらないので、固まったとみなして止めます\n", int(w.stallLimit.Seconds()))
				testwatch.StopTests(w.work)
			}
		}
	}
}
func (w *worker) stopIdleWatcher() {
	path := w.base(fmt.Sprintf("idle-watch-%d.pid", w.slot))
	if data, err := os.ReadFile(path); err == nil {
		if pid, err := strconv.Atoi(strings.TrimSpace(string(data))); err == nil {
			_ = syscall.Kill(pid, syscall.SIGTERM)
		}
	}
	_ = os.Remove(path)
}
func (w *worker) watchIdle() error {
	if w.slot == 0 || w.down {
		return nil
	}
	self, err := os.Executable()
	if err != nil {
		return err
	}
	// 依頼の実行ファイルは送信元が消すため、常駐する見張りは別名で保持する。
	binary := w.base(fmt.Sprintf("idle-watch-%d", w.slot))
	if err := run(context.Background(), "cp", self, binary); err != nil {
		return err
	}
	cmd := exec.Command(binary, "idle", strconv.Itoa(w.slot), w.sim)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err := cmd.Start(); err != nil {
		return err
	}
	pid := cmd.Process.Pid
	if err := cmd.Process.Release(); err != nil {
		return err
	}
	return os.WriteFile(w.base(fmt.Sprintf("idle-watch-%d.pid", w.slot)), []byte(fmt.Sprintln(pid)), 0644)
}
func idle(ctx context.Context, home string, args []string) error {
	if len(args) != 2 {
		return fmt.Errorf("idle requires slot and simulator")
	}
	slot, err := strconv.Atoi(args[0])
	if err != nil || slot < 1 {
		return fmt.Errorf("invalid slot")
	}
	ticker := time.NewTicker(3 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return nil
		case <-ticker.C:
			if !exists(paused) {
				continue
			}
			lock, err := tool.Lock(ctx, filepath.Join(home, "scia", fmt.Sprintf("slot-%d.lock", slot)), 0)
			if tool.Code(err) == 75 {
				continue
			}
			if err != nil {
				return err
			}
			defer lock.Close()
			err = limited(context.Background(), 40*time.Second, "xcrun", "simctl", "shutdown", args[1])
			_ = os.Remove(filepath.Join(home, "scia", fmt.Sprintf("idle-watch-%d.pid", slot)))
			return err
		}
	}
}
func (w *worker) execute(sims []string) (err error) {
	for _, name := range []string{"logs", "jobs", "results", "apps"} {
		if err := os.MkdirAll(w.base(name), 0755); err != nil {
			return err
		}
	}
	marker := w.base("jobs", w.id+".pid")
	if err := os.WriteFile(marker, []byte(fmt.Sprintln(os.Getpid())), 0644); err != nil {
		return err
	}
	defer os.Remove(marker)
	defer func() {
		if w.steps != "" {
			if data, e := os.ReadFile(w.steps); e == nil {
				for _, line := range strings.Split(strings.TrimSuffix(string(data), "\n"), "\n") {
					fmt.Println("scia-step\t" + line)
				}
			}
		}
	}()
	if err := refused(); err != nil {
		return err
	}
	lock, err := w.takeSlot(sims)
	if err != nil {
		return err
	}
	defer lock.Close()
	if w.sim == "" {
		// 前の回が残した見張りは止めない。貸し出しが止まったときに、起動したままの端末を終了するのはその見張りだけのため。
		fmt.Printf("組%dで走らせます\n", w.slot)
	} else {
		defer func() {
			watchErr := w.watchIdle()
			if err == nil {
				err = watchErr
			}
		}()
		fmt.Printf("組%d（%s）で走らせます\n", w.slot, w.sim)
		w.stopIdleWatcher()
	}
	w.work = w.base(fmt.Sprintf("tree-%d", w.slot))
	if w.copyName == "queue" {
		queueLock, e := tool.Lock(w.ctx, w.base("tree-queue.lock"), 0)
		if e == nil {
			defer queueLock.Close()
			w.work = w.base("tree-queue")
		} else if tool.Code(e) == 75 {
			w.copyName = ""
		} else {
			return e
		}
	}
	if w.sim != "" {
		if err := w.trimDerivedData(derivedDataLimit); err != nil {
			return err
		}
	}
	if err := w.prepare(); err != nil {
		return err
	}
	if err := w.unlockKeychain(); err != nil {
		return err
	}
	if w.sim != "" {
		if err := simcache.Clean(os.Stdout, simcache.Simctl{Ctx: w.ctx}, w.sim, simcache.Limit); err != nil {
			return fmt.Errorf("error: %w", err)
		}
		if err := w.boot(); err != nil {
			return err
		}
	}
	code, stopped, err := w.check()
	if err != nil {
		return err
	}
	w.prune()
	if stopped {
		fmt.Println("貸し出しを止めたので、テストを中断しました")
		return tool.ExitCode(75)
	}
	if w.ctx.Err() != nil {
		return context.Cause(w.ctx)
	}
	if code != 0 {
		if err := w.saveFailure(); err != nil {
			fmt.Fprintln(os.Stderr, err)
		}
	}
	if w.target == coreTarget {
		return w.reportCore(code)
	}
	if code == 0 && exists(filepath.Join(w.work, "DerivedData/checked")) {
		if err := run(w.ctx, "cp", "-Rc", filepath.Join(w.work, "DerivedData/checked"), w.base("apps", w.id)); err != nil {
			fmt.Fprintln(os.Stderr, err)
		}
	}
	if err := w.printLog(); err != nil {
		return err
	}
	return tool.ExitCode(code)
}
func Run(args []string) error {
	ctx, cancel := context.WithCancelCause(context.Background())
	defer cancel(nil)
	signals := make(chan os.Signal, 4)
	signal.Notify(signals, syscall.SIGTERM, syscall.SIGHUP, syscall.SIGINT)
	defer signal.Stop(signals)
	go func() {
		select {
		case s := <-signals:
			cancel(tool.ExitCode(128 + int(s.(syscall.Signal))))
		case <-ctx.Done():
		}
	}()
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	if len(args) > 0 && args[0] == "idle" {
		return idle(ctx, home, args[1:])
	}
	if len(args) < 9 {
		return fmt.Errorf("remote-test-worker requires target, tree, id, team, branch, commit, copy, swift test arguments and simulators")
	}
	switch args[0] {
	case "check", "test", "check-test", coreTarget:
	default:
		return fmt.Errorf("invalid target: %s", args[0])
	}
	if !regexp.MustCompile(`^[a-f0-9]{40,64}$`).MatchString(args[1]) || !regexp.MustCompile(`^[A-Za-z0-9_-]+$`).MatchString(args[2]) {
		return fmt.Errorf("invalid tree or job ID")
	}
	if err := os.Setenv("PATH", "/opt/homebrew/bin:"+os.Getenv("PATH")); err != nil {
		return err
	}
	w := worker{ctx: ctx, target: args[0], tree: args[1], id: args[2], team: args[3], branch: args[4], commit: args[5], copyName: args[6], testArgs: args[7], home: home, started: time.Now(), stallLimit: coreStallLimit}
	return w.execute(args[8:])
}
