package remoteworker

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"scia.tools/internal/tool"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

func git(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", args...)
	cmd.Dir = dir
	data, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %v: %v: %s", args, err, data)
	}
	return strings.TrimSpace(string(data))
}
func TestPrepareChecksTransferredTreeAndKeepsUnchangedMtime(t *testing.T) {
	home := t.TempDir()
	source := filepath.Join(home, "source")
	os.MkdirAll(filepath.Join(source, "Config"), 0755)
	for name, contents := range map[string]string{".gitignore": "Config/Local.xcconfig\nConfig/CacheLocal.xcconfig\n", "Config/shared": "fixture", "unchanged": "same"} {
		if err := os.WriteFile(filepath.Join(source, name), []byte(contents), 0644); err != nil {
			t.Fatal(err)
		}
	}
	git(t, source, "init", "-q", "-b", "main")
	git(t, source, "add", ".")
	tree := git(t, source, "write-tree")
	data, err := exec.Command("git", "-C", source, "archive", tree).Output()
	if err != nil {
		t.Fatal(err)
	}
	archive, err := os.CreateTemp(home, "archive-")
	if err != nil {
		t.Fatal(err)
	}
	defer archive.Close()
	archive.Write(data)
	t.Chdir(home)
	t.Setenv("SCIA_TOOLS_ROOT", "")
	t.Setenv("SCIA_STEP_LOG", "")
	previous := os.Stdin
	os.Stdin = archive
	defer func() { os.Stdin = previous }()
	w := worker{ctx: context.Background(), home: home, work: filepath.Join(home, "scia/tree-1"), tree: tree, id: "fixture", team: "TEAM123", copyName: "queue"}
	os.MkdirAll(w.base("logs"), 0755)
	for i := 0; i < 2; i++ {
		if _, err := archive.Seek(0, 0); err != nil {
			t.Fatal(err)
		}
		if err := w.prepare(); err != nil {
			t.Fatal(err)
		}
		if got := git(t, w.work, "write-tree"); got != tree {
			t.Fatalf("tree: %s != %s", got, tree)
		}
		if i == 0 {
			when := time.Unix(100, 0)
			if err := os.Chtimes(filepath.Join(w.work, "unchanged"), when, when); err != nil {
				t.Fatal(err)
			}
		}
	}
	info, err := os.Stat(filepath.Join(w.work, "unchanged"))
	if err != nil {
		t.Fatal(err)
	}
	if info.ModTime().Unix() != 100 {
		t.Fatal("unchanged file was rewritten")
	}
	team, err := os.ReadFile(filepath.Join(w.work, "Config/Local.xcconfig"))
	if err != nil {
		t.Fatal(err)
	}
	if string(team) != "DEVELOPMENT_TEAM = TEAM123\n" {
		t.Fatalf("team: %q", team)
	}
	w.tree = strings.Repeat("0", 40)
	archive.Seek(0, 0)
	if err := w.prepare(); err == nil || !strings.Contains(err.Error(), "treeが違います") {
		t.Fatalf("accepted wrong tree: %v", err)
	}
}
func TestFailedResultsOnlyIncludeCurrentRun(t *testing.T) {
	home := t.TempDir()
	w := worker{ctx: context.Background(), home: home, work: filepath.Join(home, "work"), id: "fixture", started: time.Unix(100, 0)}
	for name, when := range map[string]int64{"test-logs/failed-old/output": 50, "test-logs/failed-new/output": 150, "check-rest.log": 150, "check-logs/old.log": 50, "check-logs/new.log": 150} {
		path := filepath.Join(w.work, "DerivedData", name)
		os.MkdirAll(filepath.Dir(path), 0755)
		os.WriteFile(path, []byte(name), 0644)
		os.Chtimes(path, time.Unix(when, 0), time.Unix(when, 0))
		if strings.HasPrefix(name, "test-logs") {
			os.Chtimes(filepath.Dir(path), time.Unix(when, 0), time.Unix(when, 0))
		}
	}
	w.log = filepath.Join(home, "make.log")
	os.WriteFile(w.log, []byte("failure"), 0644)
	if err := w.saveFailure(); err != nil {
		t.Fatal(err)
	}
	result := w.base("results", w.id)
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

func writeSized(t *testing.T, path string, size int64) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatal(err)
	}
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	// diskUsageは実際に使うブロックで数えるので、穴のあるファイルにせず中身を書く。
	if _, err := f.Write(make([]byte, size)); err != nil {
		t.Fatal(err)
	}
}

const testLimit = 1 << 20

func TestTrimDerivedDataOnlyOverLimit(t *testing.T) {
	for _, c := range []struct {
		name    string
		size    int64
		removed bool
	}{
		{name: "上限未満なら差分ビルドのために残す", size: testLimit / 2},
		{name: "上限を超えたら消す", size: testLimit, removed: true},
	} {
		t.Run(c.name, func(t *testing.T) {
			w := worker{work: t.TempDir()}
			writeSized(t, filepath.Join(w.work, "DerivedData/Build/products"), c.size)
			writeSized(t, filepath.Join(w.work, "Sources/kept"), 1)
			if err := w.trimDerivedData(testLimit); err != nil {
				t.Fatal(err)
			}
			if exists(filepath.Join(w.work, "DerivedData")) == c.removed {
				t.Errorf("DerivedData removed: %v", !c.removed)
			}
			if !exists(filepath.Join(w.work, "Sources/kept")) {
				t.Error("removed outside DerivedData")
			}
		})
	}
}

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

// swift testと同じく、テストを動かすプロセスを別のプロセスグループで起動する。そのプロセスは終わらない。
const hungSwift = `#!/bin/sh
echo '◇ Test spins() started.'
set -m
/bin/sh "$FIXTURE_HOME/swiftpm-testing-helper" --test-bundle-path "$PWD/.build/SciaCoreTests" &
wait $!
`

// hungSwiftのプロセスが起動したら、そのPIDを返す。
func hungProcess(t *testing.T, home string) func() int {
	t.Helper()
	pid := filepath.Join(home, "helper.pid")
	t.Setenv("FIXTURE_HOME", home)
	writeFiles(t, map[string]string{filepath.Join(home, "swiftpm-testing-helper"): "echo $$ > \"$FIXTURE_HOME/helper.pid\"\nsleep 60\n"})
	return func() int {
		for deadline := time.Now().Add(30 * time.Second); time.Now().Before(deadline); time.Sleep(10 * time.Millisecond) {
			data, _ := os.ReadFile(pid)
			if n, err := strconv.Atoi(strings.TrimSpace(string(data))); err == nil {
				return n
			}
		}
		return 0
	}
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
	home := t.TempDir()
	process := hungProcess(t, home)
	ctx, cancel := context.WithCancelCause(context.Background())
	defer cancel(nil)
	w := worker{ctx: ctx, target: "check", home: home, work: filepath.Join(home, "scia/tree-1"), sim: "Scia Remote 1"}
	writeFiles(t, map[string]string{
		filepath.Join(w.work, "Makefile"):                        "check-here:\n\tcd Packages/SciaCore && swift test\n",
		filepath.Join(w.work, "Packages/SciaCore/Package.swift"): "",
		filepath.Join(home, "bin/swift"):                         hungSwift,
		filepath.Join(home, "bin/xcrun"):                         "#!/bin/sh\n",
	})
	if err := os.MkdirAll(w.base("logs"), 0755); err != nil {
		t.Fatal(err)
	}
	t.Chdir(w.work)
	t.Setenv("PATH", filepath.Join(home, "bin")+":"+os.Getenv("PATH"))
	t.Setenv("SCIA_STEP_LOG", "")
	pid := make(chan int, 1)
	go func() {
		pid <- process()
		cancel(tool.ExitCode(143))
	}()
	if code, _, err := w.check(); code != 143 || err != nil {
		t.Errorf("exit %d, %v", code, err)
	}
	expectStopped(t, <-pid)
}

// このリポジトリのMakefileで、偽のswiftを走らせる回。端末とキーチェーンの操作も偽物で、FIXTURE_HOMEのファイルに記録する。
func coreFixture(t *testing.T, swift string) *worker {
	t.Helper()
	_, file, _, _ := runtime.Caller(0)
	makefile, err := os.ReadFile(filepath.Join(filepath.Dir(file), "../../../Makefile"))
	if err != nil {
		t.Fatal(err)
	}
	home := t.TempDir()
	source := filepath.Join(home, "source")
	bin := filepath.Join(home, "bin")
	writeFiles(t, map[string]string{
		filepath.Join(source, ".gitignore"):                      "DerivedData/\nConfig/Local.xcconfig\n",
		filepath.Join(source, "Makefile"):                        string(makefile),
		filepath.Join(source, "Packages/SciaCore/Package.swift"): "",
		filepath.Join(bin, "swift"):                              swift,
		filepath.Join(bin, "pmset"):                              "#!/bin/sh\necho \"Now drawing from 'AC Power'\"\n",
		filepath.Join(bin, "security"):                           "#!/bin/sh\necho \"$*\" >> \"$FIXTURE_HOME/security-run\"\n",
		filepath.Join(bin, "xcrun"):                              "#!/bin/sh\necho \"$*\" >> \"$FIXTURE_HOME/xcrun-run\"\n",
	})
	git(t, source, "init", "-q", "-b", "main")
	git(t, source, "add", ".")
	tree := git(t, source, "write-tree")
	git(t, source, "archive", "-o", filepath.Join(home, "tree.tar"), tree)
	archive, err := os.Open(filepath.Join(home, "tree.tar"))
	if err != nil {
		t.Fatal(err)
	}
	previous := os.Stdin
	os.Stdin = archive
	t.Cleanup(func() {
		os.Stdin = previous
		archive.Close()
	})
	t.Chdir(home)
	t.Setenv("PATH", bin+":"+os.Getenv("PATH"))
	t.Setenv("SCIA_TOOLS_ROOT", "")
	t.Setenv("SCIA_STEP_LOG", "")
	t.Setenv("FIXTURE_HOME", home)
	return &worker{ctx: context.Background(), target: coreTarget, tree: tree, id: "fixture", home: home, started: time.Now().Add(-time.Second), stallLimit: time.Minute}
}

// 端末もアプリのビルドも使わない回が、ほかの回の端末と見張りと確かめたアプリに触らず、絞り込みをswift testまで元のまま渡すこと。
func TestCoreTestsLeaveSimulatorsAndAppsAlone(t *testing.T) {
	for _, tc := range []struct {
		name, swift string
		want        int
	}{
		{"passed", "echo '✔ Test run with 1 test in 1 suite passed after 0.001 seconds.'", 0},
		{"failed", `echo 添付 > "$3/attachment"; exit 1`, 2},
	} {
		t.Run(tc.name, func(t *testing.T) {
			w := coreFixture(t, "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$FIXTURE_HOME/swift-args\"\n"+tc.swift+"\n")
			w.testArgs = `--filter 'It'"'"'s$|b (c)' --filter '(?i)x'`
			watcher := w.base("idle-watch-1.pid")
			writeFiles(t, map[string]string{
				watcher: "前の回の見張り",
				w.base("tree-1/DerivedData/checked/Scia.app"): "前の回が確かめたアプリ",
			})

			if code := tool.Code(w.execute([]string{"Scia Remote 1"})); code != tc.want {
				t.Fatalf("exit %d, want %d", code, tc.want)
			}
			if data, err := os.ReadFile(filepath.Join(w.home, "xcrun-run")); !os.IsNotExist(err) {
				t.Errorf("touched a simulator: %s %v", data, err)
			}
			if data, err := os.ReadFile(watcher); err != nil || string(data) != "前の回の見張り" {
				t.Errorf("replaced the idle watcher: %q %v", data, err)
			}
			if exists(w.base("apps/fixture")) {
				t.Error("returned the app of an earlier run")
			}
			if data, err := os.ReadFile(filepath.Join(w.home, "security-run")); err != nil || !strings.Contains(string(data), "unlock-keychain") {
				t.Errorf("keychain: %q %v", data, err)
			}
			if data, err := os.ReadFile(filepath.Join(w.home, "swift-args")); err != nil || !strings.HasSuffix(string(data), "\n--filter\nIt's$|b (c)\n--filter\n(?i)x\n") {
				t.Errorf("swift test arguments: %q %v", data, err)
			}
			if tc.want != 0 {
				for _, name := range []string{"remote-output-fixture/make.log", "failed-attachments-*/attachment"} {
					if found, err := filepath.Glob(w.base("results/fixture", name)); err != nil || len(found) != 1 {
						t.Errorf("%s of the failed run: %v %v", name, found, err)
					}
				}
			}
		})
	}
}

func TestHungCoreTestsAreStoppedAndNamed(t *testing.T) {
	w := coreFixture(t, hungSwift)
	w.stallLimit = 0
	process := hungProcess(t, w.home)
	output, err := os.Create(filepath.Join(w.home, "stdout"))
	if err != nil {
		t.Fatal(err)
	}
	defer output.Close()
	previous := os.Stdout
	os.Stdout = output
	code := tool.Code(w.execute([]string{"Scia Remote 1"}))
	os.Stdout = previous
	if code != 2 {
		t.Errorf("exit %d", code)
	}
	if data, err := os.ReadFile(output.Name()); err != nil || !strings.Contains(string(data), "終わっていないテスト: spins()") {
		t.Errorf("output: %s %v", data, err)
	}
	expectStopped(t, process())
}
