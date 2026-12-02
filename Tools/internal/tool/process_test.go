package tool

import (
	"context"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"syscall"
	"testing"
	"time"
)

func TestProcessFixture(t *testing.T) {
	mode := os.Getenv("SCIA_PROCESS_FIXTURE")
	if mode == "" {
		return
	}
	dir := os.Getenv("SCIA_PROCESS_DIR")
	signals := make(chan os.Signal, 1)
	signal.Notify(signals, syscall.SIGTERM)
	if mode == "parent" {
		child := exec.Command(os.Args[0], "-test.run=^TestProcessFixture$")
		child.Env = append(os.Environ(), "SCIA_PROCESS_FIXTURE=grandchild")
		if err := child.Start(); err != nil {
			os.Exit(91)
		}
		<-signals
		os.Exit(0)
	}
	if err := os.WriteFile(filepath.Join(dir, "ready"), nil, 0600); err != nil {
		os.Exit(92)
	}
	<-signals
	if err := os.WriteFile(filepath.Join(dir, "cleaning"), nil, 0600); err != nil {
		os.Exit(93)
	}
	for {
		if _, err := os.Stat(filepath.Join(dir, "finish")); err == nil {
			break
		}
		time.Sleep(time.Millisecond)
	}
	os.Exit(0)
}

func awaitFile(t *testing.T, path string) {
	t.Helper()
	deadline := time.NewTimer(10 * time.Second)
	defer deadline.Stop()
	for {
		if _, err := os.Stat(path); err == nil {
			return
		}
		select {
		case <-deadline.C:
			t.Fatalf("waiting for %s", path)
		case <-time.After(time.Millisecond):
		}
	}
}

func TestCancellationWaitsForGrandchildCleanup(t *testing.T) {
	dir := t.TempDir()
	ctx, cancel := context.WithCancelCause(context.Background())
	defer cancel(nil)
	cmd := exec.Command(os.Args[0], "-test.run=^TestProcessFixture$")
	cmd.Env = append(os.Environ(), "SCIA_PROCESS_FIXTURE=parent", "SCIA_PROCESS_DIR="+dir)
	done := make(chan error, 1)
	go func() { done <- WaitContext(ctx, cmd) }()
	awaitFile(t, filepath.Join(dir, "ready"))
	t.Cleanup(func() { _ = os.WriteFile(filepath.Join(dir, "finish"), nil, 0600) })
	cancel(ExitCode(143))
	awaitFile(t, filepath.Join(dir, "cleaning"))
	select {
	case err := <-done:
		t.Fatalf("returned before descendant cleaned up: %v", err)
	default:
	}
	if err := os.WriteFile(filepath.Join(dir, "finish"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-done:
		if Code(err) != 143 {
			t.Fatalf("exit = %v", err)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("did not finish after cleanup")
	}
}

func TestExitCodeIsPreserved(t *testing.T) {
	if got := Code(WaitContext(context.Background(), exec.Command("sh", "-c", "exit 37"))); got != 37 {
		t.Fatalf("exit = %d", got)
	}
}

func TestLockIsExclusiveAndNotInherited(t *testing.T) {
	path := filepath.Join(t.TempDir(), "lock")
	lock, err := Lock(context.Background(), path, 0)
	if err != nil {
		t.Fatal(err)
	}
	if second, err := Lock(context.Background(), path, 0); Code(err) != 75 {
		if second != nil {
			second.Close()
		}
		t.Fatalf("second lock: %v", err)
	}
	child := exec.Command("sleep", "10")
	if err := child.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() { child.Process.Kill(); child.Wait() }()
	lock.Close()
	next, err := Lock(context.Background(), path, 0)
	if err != nil {
		t.Fatal("child inherited lock:", err)
	}
	next.Close()
}
