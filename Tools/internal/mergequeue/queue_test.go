package mergequeue

import (
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
	"syscall"
	"testing"
	"time"
)

var queueBinary string

func TestMain(m *testing.M) {
	dir, err := os.MkdirTemp("", "scia-queue-tests-")
	if err != nil {
		panic(err)
	}
	queueBinary = filepath.Join(dir, "merge-queue")
	cmd := exec.Command("go", "build", "-o", queueBinary, "../../cmd/merge-queue")
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err := cmd.Run(); err != nil {
		os.RemoveAll(dir)
		panic(err)
	}
	code := m.Run()
	os.RemoveAll(dir)
	os.Exit(code)
}

type fixture struct {
	t             *testing.T
	root, initial string
}

func (f fixture) gitAt(dir string, args ...string) string {
	f.t.Helper()
	cmd := exec.Command("git", args...)
	cmd.Dir = dir
	out, err := cmd.CombinedOutput()
	if err != nil {
		f.t.Fatalf("git %v: %v\n%s", args, err, out)
	}
	return strings.TrimSpace(string(out))
}
func (f fixture) git(args ...string) string { return f.gitAt(f.root, args...) }
func (f fixture) write(name, contents string) {
	f.t.Helper()
	if err := os.WriteFile(filepath.Join(f.root, name), []byte(contents), 0755); err != nil {
		f.t.Fatal(err)
	}
}
func newFixture(t *testing.T) fixture {
	t.Helper()
	f := fixture{t: t, root: filepath.Join(t.TempDir(), "repo")}
	if err := os.MkdirAll(filepath.Join(f.root, "Tools"), 0755); err != nil {
		t.Fatal(err)
	}
	f.git("init", "-q", "-b", "main")
	f.git("config", "user.name", "Workflow test")
	f.git("config", "user.email", "workflow@example.invalid")
	if err := os.Symlink(queueBinary, filepath.Join(f.root, "Tools/merge-queue")); err != nil {
		t.Fatal(err)
	}
	f.write("Tools/check-stamp", "#!/bin/sh\nprintf 'make check\\nmake test\\n'\n")
	f.write("Tools/run", `#!/bin/sh
name=$1
shift
if [ "$name" = generate-app-info ]; then
  [ "$*" = --check ]
  exit $?
fi
exec "$(dirname "$0")/$name" "$@"
`)
	f.write("Tools/human-review", "#!/bin/sh\n[ \"${SCIA_TEST_HUMAN_MISSING:-0}\" != 1 ] || echo README.md\nexit 0\n")
	f.write("Tools/test-dispatch", `#!/bin/sh
[ "$1 $2" = "dispatch check-test" ] || exit 90
printf '%s\n' "$(git branch --show-current)" >> "$(git rev-parse --git-common-dir)/tested"
printf 'place\tremote runner\n1700000000\twait-slot\t1\tok\nplace\tlocal-1\n1700000000\tapp-tests\t5\tok\n' >> "$SCIA_STEP_LOG"
exit "${SCIA_TEST_CHECK_EXIT:-0}"
`)
	f.git("add", ".")
	f.git("commit", "-qm", "fixture")
	f.initial = f.git("rev-parse", "HEAD")
	return f
}
func (f fixture) branch(name string) string {
	work := filepath.Join(filepath.Dir(f.root), name)
	f.git("worktree", "add", "-q", "-b", name, work, "main")
	if err := os.WriteFile(filepath.Join(work, name), []byte(name), 0644); err != nil {
		f.t.Fatal(err)
	}
	f.gitAt(work, "add", name)
	f.gitAt(work, "commit", "-qm", name)
	return work
}
func (f fixture) run(work string, env ...string) (string, int) {
	cmd := exec.Command("Tools/run", "merge-queue", "run")
	cmd.Dir = work
	cmd.Env = append(os.Environ(), env...)
	out, err := cmd.CombinedOutput()
	return string(out), tool.Code(err)
}
func TestSuccessAndTiming(t *testing.T) {
	f := newFixture(t)
	work := f.branch("feature")
	if out, code := f.run(work); code != 0 {
		t.Fatalf("exit %d: %s", code, out)
	}
	if f.git("rev-parse", "main") != f.git("rev-parse", "feature") {
		t.Fatal("main did not fast-forward")
	}
	if f.git("status", "--porcelain") != "" {
		t.Fatal("main is dirty")
	}
	data, err := os.ReadFile(filepath.Join(f.root, ".git/scia-merge-queue/timing.log"))
	if err != nil {
		t.Fatal(err)
	}
	rows := map[string][]string{}
	for _, line := range strings.Split(strings.TrimSpace(string(data)), "\n") {
		fields := strings.Split(line, "\t")
		rows[fields[2]] = fields
	}
	for name, place := range map[string]string{"check-test": "local-1", "check-test/app-tests": "local-1", "check-test/wait-slot": "remote runner"} {
		if len(rows[name]) != 6 || rows[name][5] != place {
			t.Fatalf("%s: %v", name, rows[name])
		}
	}
	if len(rows["total"]) != 5 {
		t.Fatalf("total: %v", rows["total"])
	}
}
func TestFailurePreservesMain(t *testing.T) {
	for _, tc := range []struct {
		name, env string
		code      int
	}{{"check", "SCIA_TEST_CHECK_EXIT=1", 4}, {"approval", "SCIA_TEST_HUMAN_MISSING=1", 6}} {
		t.Run(tc.name, func(t *testing.T) {
			f := newFixture(t)
			work := f.branch("feature")
			if out, code := f.run(work, tc.env); code != tc.code {
				t.Fatalf("exit %d: %s", code, out)
			}
			if f.git("rev-parse", "main") != f.initial {
				t.Fatal("main changed")
			}
		})
	}
}
func TestDirtyAndDetachedAreRejected(t *testing.T) {
	f := newFixture(t)
	work := f.branch("feature")
	if err := os.WriteFile(filepath.Join(work, "dirty"), nil, 0644); err != nil {
		t.Fatal(err)
	}
	if out, code := f.run(work); code != 2 {
		t.Fatalf("exit %d: %s", code, out)
	}
	os.Remove(filepath.Join(work, "dirty"))
	f.gitAt(work, "checkout", "--detach", "-q")
	if out, code := f.run(work); code == 0 {
		t.Fatalf("accepted detached: %s", out)
	}
	if f.git("rev-parse", "main") != f.initial {
		t.Fatal("main changed")
	}
}
func waitFor(t *testing.T, condition func() bool) {
	t.Helper()
	deadline := time.NewTimer(10 * time.Second)
	defer deadline.Stop()
	for !condition() {
		select {
		case <-deadline.C:
			t.Fatal("condition did not become true")
		case <-time.After(10 * time.Millisecond):
		}
	}
}
func TestDependencyCanBeOvertaken(t *testing.T) {
	f := newFixture(t)
	first := f.branch("first")
	second := f.branch("second")
	log, err := os.CreateTemp(t.TempDir(), "pending")
	if err != nil {
		t.Fatal(err)
	}
	defer log.Close()
	pending := exec.Command("Tools/run", "merge-queue", "run", "first")
	pending.Dir = second
	pending.Stdout = log
	pending.Stderr = log
	if err := pending.Start(); err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() { done <- pending.Wait() }()
	defer pending.Process.Signal(syscall.SIGTERM)
	waitFor(t, func() bool {
		entries, _ := filepath.Glob(filepath.Join(f.root, ".git/scia-merge-queue/[0-9]*"))
		return len(entries) > 0
	})
	if f.git("rev-parse", "main") != f.initial {
		t.Fatal("main changed before dependency")
	}
	if out, code := f.run(first); code != 0 {
		t.Fatalf("exit %d: %s", code, out)
	}
	select {
	case err := <-done:
		if err != nil {
			data, _ := os.ReadFile(log.Name())
			t.Fatalf("%v: %s", err, data)
		}
	case <-time.After(15 * time.Second):
		t.Fatal("dependency did not finish")
	}
	tested, err := os.ReadFile(filepath.Join(f.root, ".git/tested"))
	if err != nil {
		t.Fatal(err)
	}
	if string(tested) != "first\nsecond\n" {
		t.Fatalf("order: %q", tested)
	}
	for _, name := range []string{"first", "second"} {
		if _, err := os.Stat(filepath.Join(f.root, name)); err != nil {
			t.Fatal(err)
		}
	}
}
func TestCancellationDuringCheckPreservesMainAndReleasesTurn(t *testing.T) {
	f := newFixture(t)
	f.write("Tools/test-dispatch", `#!/bin/sh
trap 'exit 0' TERM
: > "$(git rev-parse --git-common-dir)/checking"
while :; do sleep 1; done
`)
	f.git("add", ".")
	f.git("commit", "-qm", "blocking check")
	f.initial = f.git("rev-parse", "HEAD")
	work := f.branch("feature")
	log, err := os.CreateTemp(t.TempDir(), "output")
	if err != nil {
		t.Fatal(err)
	}
	defer log.Close()
	cmd := exec.Command("Tools/run", "merge-queue", "run")
	cmd.Dir = work
	cmd.Stdout = log
	cmd.Stderr = log
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer cmd.Process.Kill()
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	waitFor(t, func() bool { _, err := os.Stat(filepath.Join(f.root, ".git/checking")); return err == nil })
	cmd.Process.Signal(syscall.SIGTERM)
	select {
	case err := <-done:
		if tool.Code(err) != 143 {
			data, _ := os.ReadFile(log.Name())
			t.Fatalf("exit %v: %s", err, data)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("cancellation did not finish")
	}
	if f.git("rev-parse", "main") != f.initial {
		t.Fatal("cancelled operation changed main")
	}
	entries, _ := filepath.Glob(filepath.Join(f.root, ".git/scia-merge-queue/[0-9]*"))
	if len(entries) != 0 {
		t.Fatalf("queue entries remain: %v", entries)
	}
}
