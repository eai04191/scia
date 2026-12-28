package testwatch

import (
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"testing"
	"time"
)

// startTest は、swift testの代わりのshを起動して、そこから起動された、テストを動かすプロセスと一緒に返す。
func startTest(t *testing.T) (parent *exec.Cmd, test tool.Process) {
	t.Helper()
	program := filepath.Join(t.TempDir(), "swiftpm-testing-helper")
	if out, err := exec.Command("cp", "/bin/sleep", program).CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	parent = exec.Command("/bin/sh", "-c", `"$0" 60 & wait`, program)
	if err := parent.Start(); err != nil {
		t.Fatal(err)
	}
	for deadline := time.Now().Add(10 * time.Second); test.Name != filepath.Base(program); time.Sleep(5 * time.Millisecond) {
		if time.Now().After(deadline) {
			t.Fatal("the test process did not start")
		}
		if started := tool.Descendants(parent.Process.Pid); len(started) == 1 {
			test = started[0]
		}
	}
	t.Cleanup(func() { tool.Kill([]tool.Process{test}) })
	return parent, test
}
func expectStopped(t *testing.T, test tool.Process) {
	t.Helper()
	if now, found := tool.FindProcess(test.PID); found && now.Same(test) {
		t.Errorf("left process %d of %d", test.PID, os.Getpid())
	}
}

// swift testが先に終わると、テストを動かすプロセスは子孫でなくなる。
func TestTestsThatLoseTheirParentAreStopped(t *testing.T) {
	parent, test := startTest(t)
	stall := Stall{}
	stall.Exceeds(time.Hour, time.Now())
	if err := parent.Process.Kill(); err != nil {
		t.Fatal(err)
	}
	_ = parent.Wait()
	if stall.Exceeds(time.Hour, time.Now()) {
		t.Error("reported a test process that is gone")
	}
	expectStopped(t, test)
}

// 見に行くのは数秒ごとなので、その間に起動したものは、1度も見ないうちに親を失うことがある。
func TestTestsThatWereNeverSeenAreStopped(t *testing.T) {
	parent, test := startTest(t)
	if err := parent.Process.Kill(); err != nil {
		t.Fatal(err)
	}
	_ = parent.Wait()
	stall := Stall{}
	stall.Stop()
	expectStopped(t, test)
}
