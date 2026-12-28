package localrun

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestMain(m *testing.M) {
	if len(os.Args) > 1 && os.Args[1] == Mode {
		tool.Main(func(args []string) error { return Watch(args[1:]) })
		os.Exit(0)
	}
	// 強制終了される側の代わり。
	if len(os.Args) > 1 && os.Args[1] == "caller" {
		lock, err := tool.Lock(context.Background(), os.Args[2], 0)
		if err != nil {
			panic(err)
		}
		cmd := exec.Command(os.Args[3], os.Args[4:]...)
		cmd.Stdout = os.Stdout
		os.Exit(tool.Code(Wait(context.Background(), cmd, []string{os.Args[0], Mode}, lock)))
	}
	os.Exit(m.Run())
}

// helper は、swift testと同じく、テストを動かすプロセスを別のプロセスグループで起動する。そのプロセスは終わらない。
const helper = `set -m
cp /bin/sleep "$0/swiftpm-testing-helper"
"$0/swiftpm-testing-helper" 60 &
echo $! > "$0/part"
mv "$0/part" "$0/pid"
wait`

func startedHelper(t *testing.T, dir string) tool.Process {
	t.Helper()
	for deadline := time.Now().Add(10 * time.Second); time.Now().Before(deadline); time.Sleep(5 * time.Millisecond) {
		data, err := os.ReadFile(filepath.Join(dir, "pid"))
		if err != nil {
			continue
		}
		pid, err := strconv.Atoi(strings.TrimSpace(string(data)))
		if err != nil {
			t.Fatal(err)
		}
		if process, found := tool.FindProcess(pid); found && process.Name == "swiftpm-testing-helper" {
			return process
		}
	}
	t.Fatal("the test process did not start")
	return tool.Process{}
}
func running(process tool.Process) bool {
	now, found := tool.FindProcess(process.PID)
	return found && now.Same(process)
}

func TestKilledCallerLeavesNeitherTheCommandNorTheLock(t *testing.T) {
	dir := t.TempDir()
	lock := filepath.Join(dir, "lock")
	caller := exec.Command(os.Args[0], "caller", lock, "/bin/sh", "-c", helper, dir)
	if err := caller.Start(); err != nil {
		t.Fatal(err)
	}
	test := startedHelper(t, dir)
	if _, err := tool.Lock(t.Context(), lock, 0); tool.Code(err) != 75 {
		t.Fatalf("lock while running: %v", err)
	}
	if err := caller.Process.Kill(); err != nil {
		t.Fatal(err)
	}
	_ = caller.Wait()
	freed, err := tool.Lock(t.Context(), lock, 10*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer freed.Close()
	if running(test) {
		t.Fatal("freed the lock before the test process stopped")
	}
}

func TestExitCodeOfTheCommandIsReturned(t *testing.T) {
	lock, err := os.Create(filepath.Join(t.TempDir(), "lock"))
	if err != nil {
		t.Fatal(err)
	}
	defer lock.Close()
	cmd := exec.Command("sh", "-c", `[ "$PWD" = / ] && [ "$A" = "b c" ] && exit 37`)
	cmd.Dir, cmd.Env = "/", append(os.Environ(), "A=b c")
	if err := Wait(t.Context(), cmd, []string{os.Args[0], Mode}, lock); tool.Code(err) != 37 {
		t.Fatal(err)
	}
}

func TestHungTestsAreStopped(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 20*time.Second)
	defer cancel()
	go stopHungTests(ctx, 0, time.Tick(10*time.Millisecond))
	if err := tool.WaitContext(ctx, exec.Command("/bin/sh", "-c", helper, t.TempDir())); ctx.Err() != nil {
		t.Fatalf("did not stop the test process: %v", err)
	}
}

func TestTestsLeftByAFinishedCommandAreStopped(t *testing.T) {
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	ticks, stopped := make(chan time.Time), make(chan struct{})
	go func() {
		defer close(stopped)
		stopHungTests(ctx, time.Hour, ticks)
	}()
	dir := t.TempDir()
	cmd := exec.Command("/bin/sh", "-c", helper, dir)
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	test := startedHelper(t, dir)
	// 2回目を受け取ったときには、1回目で見終えている。
	ticks <- time.Now()
	ticks <- time.Now()
	cancel()
	<-stopped
	if running(test) {
		t.Error("left the test process")
	}
	tool.Kill([]tool.Process{test})
	_ = cmd.Wait()
}
