package remoteworker

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"regexp"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/simcache"
	"scia.tools/internal/steptime"
	"scia.tools/internal/symbols"
	"scia.tools/internal/tool"
	"slices"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

const paused = "/Users/Shared/scia-runner-paused"

var (
	// 手元とつながっていない。返事を送る相手がいないので、何も送らずに終える。
	errLost         = errors.New("手元との接続が切れました")
	errNoUsableSlot = errors.New("どの枠も準備できません")
)

// refusal は、別のMacが今は依頼を受けない理由。
type refusal string

func (r refusal) Error() string { return string(r) }

type worker struct {
	ctx    context.Context
	cancel context.CancelCauseFunc
	home   string
	conn   *remotejob.Conn
	output *output

	request remotejob.Request
	// 準備に失敗して、この依頼では使わない枠
	faulty map[string]bool
	slot   *slot
	copy   workCopy
	// 作業コピーを使う別の回と重ならないようにするロック
	copyLock   *os.File
	steps, log string
	down       bool
	// 手元に返したビルドの結果
	products []string
	// そのうちのアプリの、残すと決めたデバッグ情報
	symbols symbols.Reservation
	// 枠を取った時刻
	started time.Time
	// 何も出力せずに動き続けるテストを、固まったとみなす長さ
	stallLimit time.Duration

	mutex   sync.Mutex
	allowed []string
	seen    time.Time
	// 手元から届く、packとtarのフレーム
	frames chan []byte
}

func exists(path string) bool { _, err := os.Stat(path); return err == nil }
func (w *worker) base(parts ...string) string {
	return filepath.Join(append([]string{w.home, "scia"}, parts...)...)
}
func run(ctx context.Context, name string, args ...string) error {
	cmd := exec.Command(name, args...)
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
		return refusal("別のMacが貸し出しを止めている")
	}
	data, err := exec.Command("pmset", "-g", "batt").Output()
	if err != nil || !strings.Contains(string(data), "AC Power") {
		return refusal("別のMacが電源につながっていない")
	}
	return nil
}
func (w *worker) cause() error { return context.Cause(w.ctx) }
func (w *worker) allowedSlots() []string {
	w.mutex.Lock()
	defer w.mutex.Unlock()
	return w.allowed
}

// listen は、手元から届くフレームを待ち手に渡す。届かなくなったら回を止める。
func (w *worker) listen() {
	go func() {
		ticker := time.NewTicker(time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-w.ctx.Done():
				return
			case <-ticker.C:
				w.mutex.Lock()
				silent := time.Since(w.seen)
				w.mutex.Unlock()
				if silent > remotejob.AliveLimit {
					w.cancel(errLost)
				}
			}
		}
	}()
	for {
		kind, payload, err := w.conn.Receive()
		if err != nil {
			w.cancel(errLost)
			return
		}
		w.mutex.Lock()
		w.seen = time.Now()
		if kind == remotejob.KindSlots {
			w.allowed = strings.Fields(string(payload))
		}
		w.mutex.Unlock()
		switch kind {
		case remotejob.KindPack, remotejob.KindFiles:
			select {
			case w.frames <- payload:
			case <-w.ctx.Done():
			}
		case remotejob.KindCancel:
			w.cancel(tool.ExitCode(143))
		}
	}
}
func (w *worker) event(event remotejob.Event) error {
	return w.conn.SendJSON(remotejob.KindEvent, event)
}

// stopSuperseded は、接続が切れたあとに走り続けている前の回を止める。同じ依頼が2つ同時に走り、枠を2つ使わないようにする。
func (w *worker) stopSuperseded() {
	marker := w.base("jobs", w.request.Supersedes+".pid")
	for deadline := time.Now().Add(time.Minute); time.Now().Before(deadline); time.Sleep(100 * time.Millisecond) {
		pid, running := recorded(marker)
		if !running {
			_ = os.Remove(marker)
			return
		}
		_ = syscall.Kill(pid, syscall.SIGTERM)
	}
}

// recorded は、PIDのファイルに書かれたプロセスがまだ動いていれば、そのPIDを返す。ファイルはプロセスが起動したあとに書くので、それよりあとに起動したものは、別のMacが再起動したあとに同じPIDを使っている、ほかのプロセス。
func recorded(path string) (pid int, running bool) {
	data, err := os.ReadFile(path)
	if err != nil {
		return 0, false
	}
	info, err := os.Stat(path)
	if err != nil {
		return 0, false
	}
	if pid, err = strconv.Atoi(strings.TrimSpace(string(data))); err != nil {
		return 0, false
	}
	process, running := tool.FindProcess(pid)
	return pid, running && !process.Started().After(info.ModTime())
}
func (w *worker) unlockKeychain() error {
	if err := limited(w.ctx, 15*time.Second, "security", "unlock-keychain", "-p", "", "login.keychain"); err != nil {
		return fmt.Errorf("キーチェーンを開けません: %w", err)
	}
	return nil
}
func (w *worker) boot() error {
	start := time.Now().Unix()
	ctx, cancel := context.WithTimeout(w.ctx, 150*time.Second)
	defer cancel()
	cmd := exec.Command("xcrun", "simctl", "bootstatus", w.slot.sim, "-b")
	cmd.Stderr = os.Stderr
	if err := tool.WaitContext(ctx, cmd); err != nil {
		return fmt.Errorf("%s を起動できません: %w", w.slot.sim, err)
	}
	return steptime.Record("sim-boot", start, 0, time.Now().Unix())
}
func (w *worker) shutdown() {
	if !w.request.Device {
		return
	}
	_ = limited(context.Background(), 40*time.Second, "xcrun", "simctl", "shutdown", w.slot.sim)
	w.down = true
}
func (w *worker) stopIdleWatcher() {
	path := w.base(fmt.Sprintf("idle-watch-%d.pid", w.slot.number))
	if pid, running := recorded(path); running {
		_ = syscall.Kill(pid, syscall.SIGTERM)
	}
	_ = os.Remove(path)
}
func (w *worker) watchIdle() error {
	if !w.request.Device || w.down {
		return nil
	}
	self, err := os.Executable()
	if err != nil {
		return err
	}
	// 実行ファイルは使わなくなると消すため、常駐する見張りは別名で保持する。
	binary := w.base(fmt.Sprintf("idle-watch-%d", w.slot.number))
	if err := run(context.Background(), "cp", self, binary); err != nil {
		return err
	}
	cmd := exec.Command(binary, "idle", strconv.Itoa(w.slot.number), w.slot.sim)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err := cmd.Start(); err != nil {
		return err
	}
	pid := cmd.Process.Pid
	if err := cmd.Process.Release(); err != nil {
		return err
	}
	return os.WriteFile(w.base(fmt.Sprintf("idle-watch-%d.pid", w.slot.number)), []byte(fmt.Sprintln(pid)), 0644)
}
func idle(ctx context.Context, home string, args []string) error {
	if len(args) != 2 {
		return fmt.Errorf("idle requires slot and simulator")
	}
	number, err := strconv.Atoi(args[0])
	if err != nil || number < 1 {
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
			lock, err := tool.Lock(ctx, filepath.Join(home, "scia", fmt.Sprintf("slot-%d.lock", number)), 0)
			if tool.Code(err) == remotejob.ExitBusy {
				continue
			}
			if err != nil {
				return err
			}
			defer lock.Close()
			err = limited(context.Background(), 40*time.Second, "xcrun", "simctl", "shutdown", args[1])
			_ = os.Remove(filepath.Join(home, "scia", fmt.Sprintf("idle-watch-%d.pid", number)))
			return err
		}
	}
}

// chooseCopy は、取った枠で使う作業コピーを決める。
func (w *worker) chooseCopy() error {
	name := w.slot.name
	if w.slot.kind == remotejob.SlotDevice {
		name = fmt.Sprintf("tree-%d", w.slot.number)
	}
	if w.request.Queue {
		lock, err := tool.Lock(w.ctx, w.base("tree-queue.lock"), 0)
		if err == nil {
			w.copyLock = lock
			name = "tree-queue"
		} else if tool.Code(err) != remotejob.ExitBusy {
			return err
		}
	}
	root := w.base(name)
	w.copy = workCopy{ctx: w.ctx, root: root, gitDir: filepath.Join(root, ".git"), untrusted: w.request.Proof}
	if w.request.Foreign {
		// Sciaの作業コピーで走らせると、残してある.buildとDerivedDataを、.gitignoreにないファイルとして消してしまう。
		// 受け取った中身は、走らせるコマンドが書き換えられない場所に置く。
		project := w.project(w.slot.name)
		w.copy.root, w.copy.gitDir = filepath.Join(project, "copy"), filepath.Join(project, "git")
	}
	return nil
}

// prepare は、枠を取ったあと、コマンドを走らせられる状態にする。失敗は、送られてきた中身ではなく、別のMacの側の問題。
func (w *worker) prepare() error {
	if err := w.ensureSpace(minimumFree); err != nil {
		return err
	}
	if err := w.chooseCopy(); err != nil {
		return err
	}
	start := time.Now().Unix()
	err := w.copy.open(w.ignored())
	if err == nil {
		err = w.copy.sync(w.request.Tree, w.conn, w.frames)
	}
	if err != nil {
		if w.ctx.Err() == nil {
			_ = os.WriteFile(w.copy.broken(), nil, 0644)
		}
		return fmt.Errorf("作業コピーを更新できません: %w", err)
	}
	if err := w.placeIncluded(); err != nil {
		return err
	}
	if err := steptime.Record("transfer", start, 0, time.Now().Unix()); err != nil {
		return err
	}
	if err := w.writeConfig(); err != nil {
		return err
	}
	if err := w.shareLint(); err != nil {
		return err
	}
	if w.request.Proof {
		return nil
	}
	if err := w.unlockKeychain(); err != nil {
		return err
	}
	if !w.request.Device {
		return nil
	}
	if err := simcache.Clean(os.Stdout, simcache.Simctl{Ctx: w.ctx}, w.slot.sim, simcache.Limit); err != nil {
		return err
	}
	return w.boot()
}

// ignored は、送られてきた中身に入っておらず、作業コピーを更新するときに残すものを、.gitignoreの書き方で返す。
func (w *worker) ignored() []string {
	var patterns []string
	if w.request.Foreign {
		patterns = slices.Clone(remotejob.IgnoredOutputs)
	}
	for _, path := range w.request.Include {
		patterns = append(patterns, remotejob.ExcludePattern(path))
	}
	for _, pattern := range slices.Concat(w.request.Output, w.request.Products) {
		patterns = append(patterns, remotejob.ExcludePattern(pattern), "/"+pattern)
	}
	return patterns
}

// writeConfig は、.gitignoreで除いている、マシンごとのビルド設定を書く。
func (w *worker) writeConfig() error {
	if w.request.Foreign {
		return nil
	}
	local := filepath.Join(w.copy.root, "Config/Local.xcconfig")
	if w.request.Team != "" {
		if err := os.WriteFile(local, []byte("DEVELOPMENT_TEAM = "+w.request.Team+"\n"), 0644); err != nil {
			return err
		}
	} else if err := os.Remove(local); err != nil && !os.IsNotExist(err) {
		return err
	}
	if !exists(filepath.Join(w.copy.root, "Config/Cache.xcconfig")) {
		return nil
	}
	// コンパイルキャッシュは、ほかの作業コピーがビルドした中身でも使えるよう、共有する。
	cache := fmt.Sprintf("COMPILATION_CACHE_CAS_PATH = %s\nCOMPILATION_CACHE_LIMIT_SIZE = %s\n", w.base("cache"), cacheLimit)
	// make checkはインデックスを読むが、キャッシュから戻したファイルのインデックスは、前の中身のまま残る。端末の付いた枠の作業コピーは、make checkにも使う。
	// 依頼ごとに切り替えると、そのたびに全部コンパイルし直しになるので、いつも使わない。
	if w.slot.kind == remotejob.SlotDevice || w.request.ReadsIndex {
		cache = "COMPILATION_CACHE_ENABLE_CACHING[config=Debug] = NO\n"
	}
	return os.WriteFile(filepath.Join(w.copy.root, "Config/CacheLocal.xcconfig"), []byte(cache), 0644)
}

// shareLint は、まだSciaLintをビルドしていない作業コピーに、ほかの作業コピーがビルドしたもの（Tools/run scia-lint-tool）を使わせる。最初のビルドには3分あまりかかる。
func (w *worker) shareLint() error {
	path, shared := filepath.Join(w.copy.gitDir, "scia-lint"), w.base("scia-lint")
	if w.request.Foreign || exists(path) {
		return nil
	}
	if err := os.MkdirAll(shared, 0755); err != nil {
		return err
	}
	if err := os.Symlink(shared, path); err != nil && !os.IsExist(err) {
		return err
	}
	return nil
}

// acquire は、枠を取って準備する。準備に失敗した枠は飛ばし、ほかの枠で走らせる。
func (w *worker) acquire() error {
	var reason error
	for {
		s, err := w.takeSlot()
		if errors.Is(err, errNoUsableSlot) {
			return reason
		}
		if err != nil {
			return err
		}
		// 枠を待つ間に、ほかの回が書いたものを、この回のものとして返さない。
		w.slot, w.started = s, time.Now()
		if err := w.event(remotejob.Event{Name: remotejob.EventAccepted, Slot: s.name, Sim: w.device()}); err != nil {
			return err
		}
		if w.request.Device {
			w.stopIdleWatcher()
		}
		if reason = w.prepare(); reason == nil {
			return nil
		}
		if err := w.watchIdle(); err != nil {
			fmt.Fprintln(os.Stderr, err)
		}
		if w.ctx.Err() != nil {
			return w.cause()
		}
		if w.copyLock != nil {
			w.copyLock.Close()
			w.copyLock = nil
		}
		fmt.Fprintf(os.Stderr, "別のMacの%sを使えません: %v\n", s.name, reason)
		state := w.slotState(*s)
		state.Fault = time.Now()
		if err := w.saveSlotState(*s, state); err != nil {
			return err
		}
		s.lock.Close()
		w.slot = nil
		w.faulty[s.name] = true
	}
}

// device は、走らせる端末の名前、機種、OSのバージョンを返す。
func (w *worker) device() string {
	if !w.request.Device {
		return ""
	}
	d, err := simcache.Simctl{Ctx: w.ctx}.Lookup(w.slot.sim)
	if err != nil || d.DeviceTypeIdentifier == "" {
		return w.slot.sim
	}
	return w.slot.sim + "、" + d.Description()
}

func (w *worker) serve() error {
	for _, name := range []string{"logs", "jobs", "results"} {
		if err := os.MkdirAll(w.base(name), 0755); err != nil {
			return err
		}
	}
	marker := w.base("jobs", w.request.ID+".pid")
	if err := os.WriteFile(marker, []byte(fmt.Sprintln(os.Getpid())), 0644); err != nil {
		return err
	}
	defer os.Remove(marker)
	// 使っている実行ファイルを、古いものとして片付けさせない。
	if self, err := os.Executable(); err == nil {
		_ = os.Chtimes(self, time.Now(), time.Now())
	}
	if err := w.event(remotejob.Event{Name: remotejob.EventHello, Xcode: remotejob.XcodeBuild()}); err != nil {
		return err
	}
	if w.request.Supersedes != "" {
		w.stopSuperseded()
	}
	w.steps = w.base("logs", w.request.ID+".steps")
	if err := os.Setenv("SCIA_STEP_LOG", w.steps); err != nil {
		return err
	}
	done := remotejob.Event{Name: remotejob.EventDone}
	err := w.acquire()
	if err == nil {
		done, err = w.execute()
		if watchErr := w.watchIdle(); err == nil {
			err = watchErr
		}
	}
	if w.slot != nil {
		if err := w.copy.removeIncluded(); err != nil {
			fmt.Fprintln(os.Stderr, err)
		}
	}
	w.output.close()
	w.sendSteps()
	return w.report(done, err)
}

// report は、回の終わりを手元に伝え、枠のロックを持ったまま片付ける。
func (w *worker) report(done remotejob.Event, err error) error {
	// 終わりを伝えると、手元は接続を閉じるので、続けて片付けるかは先に決める。
	tidies := w.slot != nil && w.ctx.Err() == nil
	if tidies {
		w.reserveSymbols()
	}
	var refusal refusal
	switch {
	case errors.Is(err, errLost):
		return tool.ExitCode(remotejob.ExitLost)
	case errors.As(err, &refusal):
		err = w.event(remotejob.Event{Name: remotejob.EventRefused, Text: refusal.Error()})
	case tool.Code(err) == remotejob.ExitBusy:
		err = w.event(remotejob.Event{Name: remotejob.EventBusy})
	case w.ctx.Err() != nil:
		err = w.event(remotejob.Event{Name: remotejob.EventDone, Code: tool.Code(w.cause())})
	case err != nil:
		err = w.event(remotejob.Event{Name: remotejob.EventDone, Code: remotejob.ExitRemoteFault, Text: err.Error()})
	default:
		err = w.event(done)
	}
	if tidies {
		w.tidy()
	}
	return err
}
func (w *worker) sendSteps() {
	data, err := os.ReadFile(w.steps)
	if err != nil {
		return
	}
	for _, line := range strings.Split(strings.TrimSuffix(string(data), "\n"), "\n") {
		_ = w.event(remotejob.Event{Name: remotejob.EventStep, Text: line})
	}
}

var (
	validTree = regexp.MustCompile(`^[a-f0-9]{40,64}$`)
	validID   = regexp.MustCompile(`^[A-Za-z0-9_-]+$`)
)

func Run(args []string) error {
	ctx, cancel := context.WithCancelCause(context.Background())
	defer cancel(nil)
	signals := make(chan os.Signal, 4)
	// 接続が切れてからの書き込みで、コマンドを止める前に終了しないよう、SIGPIPEも受ける。無視する設定にすると、起動したコマンドにも引き継がれる。
	signal.Notify(signals, syscall.SIGTERM, syscall.SIGHUP, syscall.SIGINT, syscall.SIGPIPE)
	defer signal.Stop(signals)
	go func() {
		for {
			select {
			case s := <-signals:
				if s == syscall.SIGPIPE {
					cancel(errLost)
				} else {
					cancel(tool.ExitCode(128 + int(s.(syscall.Signal))))
				}
			case <-ctx.Done():
				return
			}
		}
	}()
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	if len(args) > 0 && args[0] == "idle" {
		return idle(ctx, home, args[1:])
	}
	if len(args) != 1 || args[0] != "job" {
		return fmt.Errorf("remote-test-worker requires job or idle")
	}
	if err := os.Setenv("PATH", "/opt/homebrew/bin:"+os.Getenv("PATH")); err != nil {
		return err
	}
	w := &worker{ctx: ctx, cancel: cancel, home: home, conn: remotejob.NewConn(os.Stdin, os.Stdout), faulty: map[string]bool{}, seen: time.Now(), frames: make(chan []byte)}
	if err := w.receiveRequest(); err != nil {
		return err
	}
	// ここから先、標準出力に書いたものは、すべてフレームに入れて送る。
	if w.output, err = redirect(w); err != nil {
		return err
	}
	go w.listen()
	// 相手のいない接続へ送るところで止まっていても、枠を返せるようにする。
	context.AfterFunc(ctx, func() {
		time.Sleep(2 * time.Minute)
		os.Exit(1)
	})
	return w.serve()
}
