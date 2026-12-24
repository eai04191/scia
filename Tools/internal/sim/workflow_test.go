package sim

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
	"testing"
	"time"
)

var simBinary string

func TestMain(m *testing.M) {
	dir, err := os.MkdirTemp("", "scia-sim-tests-")
	if err != nil {
		panic(err)
	}
	simBinary = filepath.Join(dir, "sim")
	cmd := exec.Command("go", "build", "-o", simBinary, "../../cmd/sim")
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

type simFixture struct {
	t            *testing.T
	root, record string
	env          []string
}

func newSimFixture(t *testing.T) simFixture {
	root := t.TempDir()
	physical, err := filepath.EvalSymlinks(root)
	if err != nil {
		t.Fatal(err)
	}
	root = physical
	cmd := exec.Command("git", "init", "-q", root)
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	for _, dir := range []string{"bin", ".git/sim-locks"} {
		if err := os.MkdirAll(filepath.Join(root, dir), 0755); err != nil {
			t.Fatal(err)
		}
	}
	f := simFixture{t, root, filepath.Join(root, "axe-arguments"), append(os.Environ(), "PATH="+filepath.Join(root, "bin")+":"+os.Getenv("PATH"), "SCIA_TOOLS_ROOT="+root)}
	f.script("xcrun", `[ "$*" = 'simctl list devices -j' ] || exit 90
printf '%s\n' '{"devices":{"runtime":[{"name":"Scia 1","udid":"11111111-1111-1111-1111-111111111111"},{"name":"Scia 2","udid":"22222222-2222-2222-2222-222222222222"}]}}'`)
	f.script("axe", `printf '%s\n' "$@" > "$SCIA_TEST_RECORD"`)
	f.env = append(f.env, "SCIA_TEST_RECORD="+f.record)
	f.script("ps", "exit 0")
	return f
}
func (f simFixture) script(name, body string) {
	f.t.Helper()
	if err := os.WriteFile(filepath.Join(f.root, "bin", name), []byte("#!/bin/sh\n"+body+"\n"), 0755); err != nil {
		f.t.Fatal(err)
	}
}
func (f simFixture) run(args ...string) (string, int) {
	f.t.Helper()
	cmd := exec.Command(simBinary, args...)
	cmd.Dir = f.root
	cmd.Env = f.env
	out, err := cmd.CombinedOutput()
	return string(out), tool.Code(err)
}
func (f simFixture) lease() {
	f.t.Helper()
	if err := os.WriteFile(filepath.Join(f.root, ".git/sim-locks/Scia 1.lease"), []byte(fmt.Sprintf("%d %s\n", time.Now().Unix(), f.root)), 0644); err != nil {
		f.t.Fatal(err)
	}
}
func TestAxeOnlyUsesLeasedDevice(t *testing.T) {
	f := newSimFixture(t)
	if out, code := f.run("axe", "Scia 1", "tap", "-x", "20", "-y", "30"); code == 0 {
		t.Fatalf("unleased accepted: %s", out)
	}
	if _, err := os.Stat(f.record); !os.IsNotExist(err) {
		t.Fatal("axe was called")
	}
	f.lease()
	if out, code := f.run("axe", "Scia 1", "tap", "-x", "20", "-y", "30"); code != 0 {
		t.Fatalf("exit %d: %s", code, out)
	}
	args, err := os.ReadFile(f.record)
	if err != nil {
		t.Fatal(err)
	}
	if string(args) != "tap\n--udid\n11111111-1111-1111-1111-111111111111\n-x\n20\n-y\n30\n" {
		t.Fatalf("arguments: %s", args)
	}
	os.Remove(f.record)
	if out, code := f.run("axe", "Scia 2", "tap", "-x", "20", "-y", "30"); code == 0 {
		t.Fatalf("wrong device accepted: %s", out)
	}
}
func TestAxeKeepsTerminatorAndRejectsOverrides(t *testing.T) {
	f := newSimFixture(t)
	f.lease()
	if out, code := f.run("axe", "Scia 1", "type", "--", "--help"); code != 0 {
		t.Fatalf("exit %d: %s", code, out)
	}
	data, err := os.ReadFile(f.record)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.HasSuffix(string(data), "--\n--help\n") || strings.Index(string(data), "--udid") > strings.Index(string(data), "--\n") {
		t.Fatalf("arguments: %q", data)
	}
	os.Remove(f.record)
	for _, args := range [][]string{{"tap", "--udid", "other"}, {"tap", "--udid=other"}, {"batch", "steps.json"}, {"agent", "tap"}, {"clipboard", "paste"}} {
		if out, code := f.run(append([]string{"axe", "Scia 1"}, args...)...); code == 0 {
			t.Fatalf("accepted %v: %s", args, out)
		}
	}
	if _, err := os.Stat(f.record); !os.IsNotExist(err) {
		t.Fatal("axe was called")
	}
}
func TestBackgroundProcessIsAssociatedWithWorktree(t *testing.T) {
	f := newSimFixture(t)
	f.script("ps", `printf '%s\n' '900001 1 codex app-server' '900002 900001 xcrun simctl io Scia 1 recordVideo movie.mp4'`)
	f.script("lsof", `printf 'n%s\n' "$SCIA_TEST_PROCESS_CWD"`)
	f.env = append(f.env, "SCIA_TEST_PROCESS_CWD="+f.root)
	if out, code := f.run("__acquire_try", f.root, "Scia 1"); code != 0 {
		t.Fatalf("own worktree: %d: %s", code, out)
	}
	os.Remove(filepath.Join(f.root, ".git/sim-locks/Scia 1.lease"))
	other := filepath.Join(f.root, "other")
	if out, err := exec.Command("git", "init", "-q", other).CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	f.env = append(f.env, "SCIA_TEST_PROCESS_CWD="+other)
	if out, code := f.run("__acquire_try", f.root, "Scia 1"); code != 75 {
		t.Fatalf("other worktree: %d: %s", code, out)
	}
}
func TestDestinationPicksNewestAvailableDeviceByIdentifier(t *testing.T) {
	f := newSimFixture(t)
	f.script("xcrun", `[ "$*" = 'simctl list devices -j' ] || exit 90
cat <<'JSON'
{"devices":{
"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[{"name":"Scia 1","udid":"scia-27-2","isAvailable":true},{"name":"iPhone Air","udid":"air-27-2","isAvailable":true}],
"com.apple.CoreSimulator.SimRuntime.iOS-27-10":[{"name":"iPhone Air","udid":"air-27-10","isAvailable":true}],
"com.apple.CoreSimulator.SimRuntime.iOS-28-0":[{"name":"iPhone Air","udid":"air-28-0","isAvailable":false},{"name":"iPhone 17","udid":"17-28-0","isAvailable":false}],
"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{"name":"iPhone Air","udid":"air-26-5","isAvailable":true}]}}
JSON`)
	for name, id := range map[string]string{"Scia 1": "scia-27-2", "iPhone Air": "air-27-10"} {
		if out, code := f.run("destination", name); code != 0 || out != "platform=iOS Simulator,id="+id+"\n" {
			t.Errorf("%s: exit %d: %s", name, code, out)
		}
	}
	for _, name := range []string{"iPhone 17", "iPhone"} {
		if out, code := f.run("destination", name); code == 0 || !strings.Contains(out, name) {
			t.Errorf("%s: exit %d: %s", name, code, out)
		}
	}
}
