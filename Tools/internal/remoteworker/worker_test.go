package remoteworker

import (
	"context"
	"errors"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

func writeFiles(t *testing.T, files map[string]string) {
	t.Helper()
	for path, contents := range files {
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(contents), 0755); err != nil {
			t.Fatal(err)
		}
	}
}

// startedJob は、枠を取って作業コピーを用意したところまで済んだ回。swiftは、作業コピーのPackages/SciaCoreで走る偽のコマンド。
func startedJob(t *testing.T, ctx context.Context, swift string) *worker {
	t.Helper()
	home, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	w := &worker{ctx: ctx, home: home, started: time.Now().Add(-time.Second), stallLimit: stallLimit, output: &output{conn: remotejob.NewConn(nil, io.Discard), last: time.Now()}}
	w.slot = &slot{name: "quick-1", kind: remotejob.SlotQuick, number: 1}
	w.copy = workCopy{ctx: ctx, root: w.base("quick-1"), gitDir: w.base("quick-1/.git")}
	w.request = remotejob.Request{ID: "fixture", Tree: "tree", Dir: "Packages/SciaCore", Command: []string{"swift", "test"}, Report: remotejob.ReportCore, Limit: time.Minute}
	writeFiles(t, map[string]string{
		filepath.Join(w.copy.root, "Packages/SciaCore/Package.swift"): "",
		filepath.Join(home, "bin/swift"):                              "#!/bin/sh\n" + swift,
		w.base("logs/.keep"):                                          "",
	})
	t.Setenv("PATH", filepath.Join(home, "bin")+":"+os.Getenv("PATH"))
	t.Setenv("SCIA_STEP_LOG", "")
	t.Setenv("FIXTURE_HOME", home)
	return w
}

// swift testと同じく、テストを動かすプロセスを別のプロセスグループで起動する。そのプロセスは終わらない。
const hungSwift = `echo '◇ Test spins() started.'
set -m
cp /bin/sleep "$FIXTURE_HOME/swiftpm-testing-helper"
"$FIXTURE_HOME/swiftpm-testing-helper" 60 &
echo $! > "$FIXTURE_HOME/helper.pid"
wait $!
`

// hungProcess は、hungSwiftのプロセスが起動するのを待って、そのPIDを返す。
func hungProcess(home string) int {
	for deadline := time.Now().Add(30 * time.Second); time.Now().Before(deadline); time.Sleep(10 * time.Millisecond) {
		data, _ := os.ReadFile(filepath.Join(home, "helper.pid"))
		if n, err := strconv.Atoi(strings.TrimSpace(string(data))); err == nil {
			return n
		}
	}
	return 0
}
func expectStopped(t *testing.T, pid int) {
	t.Helper()
	if pid == 0 {
		t.Fatal("the test process did not start")
	}
	// 親が先に終わったプロセスは、launchdが片付けるまで残って見える。
	for deadline := time.Now().Add(10 * time.Second); syscall.Kill(pid, 0) == nil; time.Sleep(10 * time.Millisecond) {
		if time.Now().After(deadline) {
			_ = syscall.Kill(pid, syscall.SIGKILL)
			t.Fatal("left the test process running")
		}
	}
}

func TestInterruptedRunStopsTestProcesses(t *testing.T) {
	ctx, cancel := context.WithCancelCause(context.Background())
	defer cancel(nil)
	w := startedJob(t, ctx, hungSwift)
	pid := make(chan int, 1)
	go func() {
		pid <- hungProcess(w.home)
		cancel(tool.ExitCode(143))
	}()
	if _, err := w.check(); tool.Code(err) != 143 {
		t.Errorf("unexpected result: %v", err)
	}
	expectStopped(t, <-pid)
}

func TestHungTestsInACheckAreStopped(t *testing.T) {
	w := startedJob(t, context.Background(), hungSwift)
	w.request.Report, w.stallLimit = remotejob.ReportSummary, 0
	if code, err := w.check(); code == 0 || err != nil {
		t.Errorf("code %d, %v", code, err)
	}
	expectStopped(t, hungProcess(w.home))
}

func TestHungTestsAreStoppedAndNamed(t *testing.T) {
	w := startedJob(t, context.Background(), hungSwift)
	w.stallLimit = 0
	output, err := os.Create(filepath.Join(w.home, "stdout"))
	if err != nil {
		t.Fatal(err)
	}
	defer output.Close()
	previous := os.Stdout
	os.Stdout = output
	done, err := w.execute()
	os.Stdout = previous
	if done.Code == 0 || err != nil {
		t.Errorf("code %d, %v", done.Code, err)
	}
	if data, err := os.ReadFile(output.Name()); err != nil || !strings.Contains(string(data), "終わっていないテスト: spins()") {
		t.Errorf("output: %s %v", data, err)
	}
	expectStopped(t, hungProcess(w.home))
}

func TestRunOverTheTimeLimitIsStopped(t *testing.T) {
	w := startedJob(t, context.Background(), "sleep 60\n")
	w.request.Limit = 100 * time.Millisecond
	if code, err := w.check(); code != remotejob.ExitTimeout || err != nil {
		t.Fatalf("code %d, %v", code, err)
	}
}

func TestFailedResultsOnlyIncludeCurrentRun(t *testing.T) {
	w := startedJob(t, context.Background(), "")
	w.request.Report = remotejob.ReportSummary
	w.started = time.Unix(100, 0)
	for name, when := range map[string]int64{"test-logs/failed-old/output": 50, "test-logs/failed-new/output": 150, "check-rest.log": 150, "check-logs/old.log": 50, "check-logs/new.log": 150} {
		path := filepath.Join(w.copy.root, "DerivedData", name)
		writeFiles(t, map[string]string{path: name})
		paths := []string{path}
		if strings.HasPrefix(name, "test-logs") {
			paths = append(paths, filepath.Dir(path))
		}
		for _, path := range paths {
			if err := os.Chtimes(path, time.Unix(when, 0), time.Unix(when, 0)); err != nil {
				t.Fatal(err)
			}
		}
	}
	w.log = filepath.Join(w.home, "make.log")
	writeFiles(t, map[string]string{w.log: "failure"})
	if saved, err := w.saveFailure(); !saved || err != nil {
		t.Fatalf("saved %v, %v", saved, err)
	}
	result := w.base("results", w.request.ID)
	for _, name := range []string{"failed-new/output", "remote-output-fixture/make.log", "remote-output-fixture/new.log", "remote-output-fixture/check-rest.log"} {
		if !exists(filepath.Join(result, name)) {
			t.Errorf("missing %s", name)
		}
	}
	for _, name := range []string{"failed-old", "remote-output-fixture/old.log"} {
		if exists(filepath.Join(result, name)) {
			t.Errorf("copied stale %s", name)
		}
	}
}

func TestTrimRemovesBuildOutputsOnlyOverLimit(t *testing.T) {
	const limit = 1 << 20
	for _, c := range []struct {
		name  string
		sizes map[string]int64
		kept  []string
	}{
		{"上限未満なら差分ビルドのために残す", map[string]int64{"DerivedData": limit / 4, "Packages/SciaCore/.build": limit / 4}, []string{"DerivedData", "Packages/SciaCore/.build"}},
		{"合わせて上限を超えたら、半分に収まるまで消す", map[string]int64{"DerivedData": limit * 3 / 4, "Packages/SciaCore/.build": limit / 3}, []string{"Packages/SciaCore/.build"}},
	} {
		t.Run(c.name, func(t *testing.T) {
			root := t.TempDir()
			writeFiles(t, map[string]string{filepath.Join(root, "Sources/kept"): "x"})
			for name, size := range c.sizes {
				// 実際に使うブロックで数えるので、穴のあるファイルにせず中身を書く。
				writeFiles(t, map[string]string{filepath.Join(root, name, "products"): strings.Repeat("x", int(size))})
			}
			if err := trim(root, limit); err != nil {
				t.Fatal(err)
			}
			want := map[string]bool{"Sources/kept": true}
			for _, name := range c.kept {
				want[name] = true
			}
			for _, name := range []string{"Sources/kept", "DerivedData", "Packages/SciaCore/.build"} {
				if exists(filepath.Join(root, name)) != want[name] {
					t.Errorf("%s: kept %v, want %v", name, !want[name], want[name])
				}
			}
		})
	}
}

func TestLowDiskSpaceRemovesOutputsOfIdleSlots(t *testing.T) {
	w := startedJob(t, context.Background(), "")
	w.request.Sims = []string{"Scia Remote 1", "Scia Remote 2"}
	outputs := map[string]string{
		"own":     w.base("quick-1/DerivedData"),
		"idle":    w.base("quick-2/Packages/SciaCore/.build"),
		"project": w.base("quick-2.projects/other-0123/.build"),
		"busy":    w.base("tree-1/DerivedData"),
		"device":  w.base("tree-2/DerivedData"),
		"merge":   w.base("tree-queue/DerivedData"),
		"new app": w.base("apps/new"),
		"old app": w.base("apps/old"),
	}
	for _, path := range outputs {
		writeFiles(t, map[string]string{filepath.Join(path, "products"): "x"})
	}
	if err := os.Chtimes(outputs["old app"], time.Unix(0, 0), time.Unix(0, 0)); err != nil {
		t.Fatal(err)
	}
	lock, err := tool.Lock(context.Background(), w.base("slot-1.lock"), 0)
	if err != nil {
		t.Fatal(err)
	}
	defer lock.Close()
	if err := w.ensureSpace(0); err != nil || !exists(outputs["idle"]) {
		t.Fatalf("removed outputs with enough space: %v", err)
	}
	if err := w.ensureSpace(1 << 62); err == nil {
		t.Fatal("accepted a run without enough space")
	}
	for name, want := range map[string]bool{"own": true, "busy": true, "idle": false, "project": false, "device": false, "merge": false, "new app": true, "old app": false} {
		if exists(outputs[name]) != want {
			t.Errorf("%s: kept %v, want %v", name, !want, want)
		}
	}
}

func TestOldProjectCopiesAreRemoved(t *testing.T) {
	dir := t.TempDir()
	for i := range projectLimit + 2 {
		path := filepath.Join(dir, strconv.Itoa(i))
		writeFiles(t, map[string]string{filepath.Join(path, "file"): "x"})
		if err := os.Chtimes(path, time.Unix(int64(i), 0), time.Unix(int64(i), 0)); err != nil {
			t.Fatal(err)
		}
	}
	pruneProjects(dir)
	for i := range projectLimit + 2 {
		if want := i >= 2; exists(filepath.Join(dir, strconv.Itoa(i))) != want {
			t.Errorf("project %d: kept %v, want %v", i, !want, want)
		}
	}
}

func TestSlotPreference(t *testing.T) {
	w := startedJob(t, context.Background(), "")
	w.faulty = map[string]bool{}
	w.request.Sims = []string{"Scia Remote 1", "Scia Remote 2"}
	w.request.Source = "/here"
	w.allowed = []string{remotejob.SlotQuick, remotejob.SlotDevice}
	now := time.Now()
	order := func(states map[string]slotState) string {
		t.Helper()
		var names []string
		for _, s := range allSlots(w.request.Sims) {
			if err := w.saveSlotState(s, states[s.name]); err != nil {
				t.Fatal(err)
			}
		}
		for _, s := range w.candidates() {
			names = append(names, s.name)
		}
		return strings.Join(names, " ")
	}
	for _, tc := range []struct {
		name   string
		states map[string]slotState
		want   string
	}{
		{"least recently used", map[string]slotState{"quick-1": {Used: now}, "slot-1": {Used: now}}, "quick-2 quick-1 slot-2 slot-1"},
		{"same source", map[string]slotState{"quick-1": {Used: now.Add(-time.Hour)}, "quick-2": {Used: now, Source: "/here"}}, "quick-2 quick-1 slot-1 slot-2"},
		{"newest build of the same source", map[string]slotState{"quick-1": {Used: now.Add(-time.Hour), Source: "/here"}, "quick-2": {Used: now, Source: "/here"}, "slot-1": {Used: now, Source: "/here"}, "slot-2": {Used: now.Add(-time.Hour), Source: "/here"}}, "quick-2 quick-1 slot-1 slot-2"},
		{"recent fault", map[string]slotState{"quick-1": {Fault: now, Source: "/here"}, "slot-1": {Fault: now.Add(-time.Hour)}}, "quick-2 quick-1 slot-1 slot-2"},
	} {
		if got := order(tc.states); got != tc.want {
			t.Errorf("%s: %s, want %s", tc.name, got, tc.want)
		}
	}
	// Sciaでない中身の作業コピーは、枠を最後に使った場所が替わっても残っている。
	w.request.Foreign = true
	writeFiles(t, map[string]string{filepath.Join(w.project("quick-1"), "copy/file"): "x"})
	if got, want := order(map[string]slotState{"quick-1": {Used: now}, "quick-2": {Source: "/here"}}), "quick-1 quick-2 slot-1 slot-2"; got != want {
		t.Errorf("own project: %s, want %s", got, want)
	}
	copies := []string{w.project("quick-1"), w.project("quick-2")}
	writeFiles(t, map[string]string{filepath.Join(copies[1], "copy/file"): "x"})
	for i, used := range []time.Time{now, now.Add(-time.Hour)} {
		if err := os.Chtimes(copies[i], used, used); err != nil {
			t.Fatal(err)
		}
	}
	if got, want := order(map[string]slotState{"quick-1": {Used: now}}), "quick-1 quick-2 slot-1 slot-2"; got != want {
		t.Errorf("newest copy of the project: %s, want %s", got, want)
	}
}

// hangUp は、終わりを伝えられると、すぐに接続を閉じる手元の側。
type hangUp struct{ cancel context.CancelCauseFunc }

func (h hangUp) Write(data []byte) (int, error) {
	h.cancel(errLost)
	return len(data), nil
}

func TestSymbolsAreKeptAfterTheAskerHangsUp(t *testing.T) {
	ctx, cancel := context.WithCancelCause(t.Context())
	w := startedJob(t, ctx, "")
	w.conn, w.products = remotejob.NewConn(nil, hangUp{cancel}), []string{"DerivedData/Scia.app"}
	t.Setenv("HOME", w.home)
	program, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	app := filepath.Join(w.copy.root, w.products[0])
	writeFiles(t, map[string]string{filepath.Join(app, "Info.plist"): "", filepath.Join(w.home, "bin/xcrun"): "#!/bin/sh\nmkdir -p \"$3/Contents/Resources/DWARF\" && touch \"$3/Contents/Resources/DWARF/Scia\"\n"})
	if err := os.Symlink(program, filepath.Join(app, "Scia.debug.dylib")); err != nil {
		t.Fatal(err)
	}
	if err := w.report(remotejob.Event{Name: remotejob.EventDone}, nil); err != nil {
		t.Fatal(err)
	}
	if kept, _ := filepath.Glob(w.base("symbols/*.dSYM")); ctx.Err() == nil || len(kept) != 1 {
		t.Fatalf("kept %v", kept)
	}
}

func TestSimulatorThatDoesNotAnswerIsNotWaitedForever(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 200*time.Millisecond)
	defer cancel()
	w := startedJob(t, ctx, "")
	w.slot.sim, w.request.Device, w.request.TestApp = "Scia Remote 1", true, "app"
	writeFiles(t, map[string]string{filepath.Join(w.home, "bin/xcrun"): "#!/bin/sh\nexec sleep 60\n"})
	started := time.Now()
	if got := w.device(); got != "Scia Remote 1" {
		t.Errorf("device: %q", got)
	}
	if found, err := w.collectTestFiles(); found || err == nil {
		t.Errorf("files: %v %v", found, err)
	}
	if waited := time.Since(started); waited > 30*time.Second {
		t.Errorf("waited %s", waited)
	}
}

func TestWaitingRequestIsRefusedWhenTheOtherMacStopsLending(t *testing.T) {
	w := startedJob(t, context.Background(), "")
	writeFiles(t, map[string]string{filepath.Join(w.home, "bin/pmset"): "#!/bin/sh\necho \"Now drawing from 'Battery Power'\"\n"})
	var refusal refusal
	if _, err := w.takeSlot(); !errors.As(err, &refusal) {
		t.Fatalf("took a slot: %v", err)
	}
}

// 別のMacが再起動すると、残ったファイルに書いてあるPIDを、無関係なプロセスが使っていることがある。
func TestProcessesThatReuseAPIDAreNotStopped(t *testing.T) {
	w := startedJob(t, context.Background(), "")
	w.request.Supersedes = "old"
	for name, stop := range map[string]func(){"idle-watch-1.pid": w.stopIdleWatcher, "jobs/old.pid": w.stopSuperseded} {
		for _, reused := range []bool{false, true} {
			cmd := exec.Command("sleep", "60")
			if err := cmd.Start(); err != nil {
				t.Fatal(err)
			}
			ended := make(chan struct{})
			go func() {
				_ = cmd.Wait()
				close(ended)
			}()
			path, limit := w.base(name), 30*time.Second
			writeFiles(t, map[string]string{path: strconv.Itoa(cmd.Process.Pid) + "\n"})
			if reused {
				written := time.Now().Add(-time.Hour)
				if err := os.Chtimes(path, written, written); err != nil {
					t.Fatal(err)
				}
				limit = 300 * time.Millisecond
			}
			stop()
			stopped := true
			select {
			case <-ended:
			case <-time.After(limit):
				stopped = false
			}
			_ = cmd.Process.Kill()
			<-ended
			if stopped == reused || exists(path) {
				t.Errorf("%s: reused %v, stopped %v, left the file %v", name, reused, stopped, exists(path))
			}
		}
	}
}

func TestLocalizeReplacesOnlyTheSource(t *testing.T) {
	for _, tc := range []struct{ source, text, want string }{
		{"/Volumes/w/scia", "cd /Volumes/w/scia/Packages && ls '/Volumes/w/scia'", "cd /copy/Packages && ls '/copy'"},
		{"/Volumes/w/scia", "-resultBundlePath=/Volumes/w/scia/a:/Volumes/w/scia", "-resultBundlePath=/copy/a:/copy"},
		{"/Volumes/w/scia", "/Volumes/w/scia-2/a /Volumes/w/scia.old /Volumes/w/scia写", "/Volumes/w/scia-2/a /Volumes/w/scia.old /Volumes/w/scia写"},
		{"/private/tmp/x", "/tmp/x/a /private/tmp/x/b", "/copy/a /copy/b"},
		{"", "/a", "/a"},
	} {
		if got := localize(tc.text, tc.source, "/copy"); got != tc.want {
			t.Errorf("%s: got %q, want %q", tc.source, got, tc.want)
		}
	}
}

func TestCopiesShareTheBuildsOfSciaLint(t *testing.T) {
	w := startedJob(t, context.Background(), "")
	own := w.base("tree-1/.git/scia-lint/bin")
	writeFiles(t, map[string]string{filepath.Join(own, "key"): "", filepath.Join(w.copy.gitDir, "HEAD"): ""})
	for range 2 {
		if err := w.shareLint(); err != nil {
			t.Fatal(err)
		}
	}
	writeFiles(t, map[string]string{filepath.Join(w.copy.gitDir, "scia-lint/bin/key"): ""})
	if !exists(w.base("scia-lint/bin/key")) {
		t.Error("the build stays in the copy")
	}
	// 自分でビルドしたものがある作業コピーは、そのまま使い続ける。
	w.copy.gitDir = w.base("tree-1/.git")
	if err := w.shareLint(); err != nil {
		t.Fatal(err)
	}
	if info, err := os.Lstat(filepath.Dir(own)); err != nil || !info.IsDir() {
		t.Errorf("replaced the builds of the copy: %v %v", info, err)
	}
}
