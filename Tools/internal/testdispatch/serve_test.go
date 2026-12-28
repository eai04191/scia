package testdispatch

import (
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/agentshim"
	"strings"
	"testing"
)

// proof は、使い捨ての複製と、その中で走るCodexに渡すフォルダー。
type proof struct {
	fixture
	copy, dir string
	serving   *run
}

func newProof(t *testing.T) proof {
	t.Helper()
	f := newFixture(t)
	// Unixソケットのパスは104バイトまでなので、短い場所に置く。
	dir, err := os.MkdirTemp("", "p")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	p := proof{fixture: f, copy: filepath.Join(f.dir, "copy"), dir: dir}
	f.git("clone", "-q", "--shared", f.root, p.copy)
	return p
}

// serve は、sandboxの外で依頼を待つ処理を起動する。
func (p *proof) serve() {
	p.t.Helper()
	p.serving = p.start("", "serve", p.copy, p.dir)
	p.until("the socket", func() bool { return exists(filepath.Join(p.dir, agentshim.SocketName)) })
}

// call は、複製の中で、差し替えたコマンドを呼ぶ。
func (p proof) call(name string, args ...string) *run {
	p.t.Helper()
	bin := filepath.Join(p.dir, agentshim.CommandsName)
	r := &run{cmd: exec.Command(filepath.Join(bin, name), args...), done: make(chan struct{})}
	r.cmd.Dir = filepath.Join(p.copy, "Packages/SciaCore")
	r.cmd.Env = append(p.env, "PATH="+bin+":"+filepath.Join(p.fixture.dir, "bin")+":"+os.Getenv("PATH"))
	p.launch(r)
	return r
}

func TestProofRunsOnTheOtherMacAwayFromItsFiles(t *testing.T) {
	p := newProof(t)
	p.serve()
	here, err := filepath.Abs("serve_test.go")
	if err != nil {
		t.Fatal(err)
	}
	if strings.HasPrefix(here, "/private/tmp/") || strings.HasPrefix(here, "/tmp/") {
		t.Skip("proofの中から一時フォルダーは読めるので、作業ツリーが一時フォルダーにあると確かめられない")
	}
	p.set("swift", `pwd; cat Sources/a.txt "`+here+`"; echo "$HOME" > "$FIXTURE/proof-home"
mv ../../../copy ../../../moved; /bin/rm -rf ../../../git; launchctl submit -l scia.proof -- /usr/bin/true && echo submitted
echo changed > Sources/a.txt; exit 3`)
	r := p.wait(p.call("swift", "test", "--filter", "A"))
	p.expect(r, 3)
	if want := p.copy + "/Packages/SciaCore\na\n"; r.stdout.String() != want {
		t.Fatalf("stdout: %q, want %q\n%s", r.stdout.String(), want, r.stderr.String())
	}
	if got := p.read("swift-run"); got != "test --filter A\n" {
		t.Fatalf("swift: %q", got)
	}
	if home := p.read("proof-home"); !strings.HasPrefix(home, p.remote("quick-1.projects")+"/copy-") {
		t.Fatalf("home: %q", home)
	}
	// 前の回が触れなかったので、作業コピーは壊れておらず、そのまま使える。
	p.set("swift", `echo changed > Sources/a.txt`)
	r = p.wait(p.call("swift", "build"))
	p.expect(r, 0)
	if data, err := os.ReadFile(filepath.Join(p.copy, "Packages/SciaCore/Sources/a.txt")); err != nil || string(data) != "changed\n" {
		t.Fatalf("a.txt: %q %v\n%s", data, err, r.stderr.String())
	}
	if strings.Contains(r.stderr.String(), "使えません") {
		t.Fatalf("broke the work copy: %s", r.stderr.String())
	}
}

func TestProofPassesOtherCallsToTheRealCommand(t *testing.T) {
	p := newProof(t)
	p.serve()
	p.set("swift", `echo real`)
	r := p.wait(p.call("swift", "--version"))
	p.expect(r, 0)
	if r.stdout.String() != "real\n" || p.read("swift-run") != "--version\n" || exists(p.remote("logs")) {
		t.Fatalf("%q %q", r.stdout.String(), p.read("swift-run"))
	}
	p.expect(p.wait(p.call("xcodebuild", "-scheme", "Scia")), 1)
	p.expect(p.wait(p.call("xcrun", "swift", "test")), 0)
	if got := p.read("swift-run"); got != "--version\ntest\n" {
		t.Fatalf("swift: %q", got)
	}
}

func TestProofUsesNothingFromTheCopyOutsideTheSandbox(t *testing.T) {
	p := newProof(t)
	p.serve()
	escaped := "touch " + filepath.Join(p.fixture.dir, "escaped")
	for _, path := range []string{"Tools/run", ".git/hooks/post-index-change", "fsmonitor", "filter"} {
		script(t, filepath.Join(p.copy, path), escaped)
	}
	for _, args := range [][]string{{"core.fsmonitor", filepath.Join(p.copy, "fsmonitor")}, {"filter.x.clean", filepath.Join(p.copy, "filter")}, {"core.hooksPath", filepath.Join(p.copy, ".git/hooks")}} {
		if err := exec.Command("git", append([]string{"-C", p.copy, "config"}, args...)...).Run(); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(p.copy, ".gitattributes"), []byte("*.txt filter=x\n"), 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(p.copy, "Packages/SciaCore/Sources/a.txt"), []byte("edited in the copy\n"), 0644); err != nil {
		t.Fatal(err)
	}
	p.set("swift", `cat Sources/a.txt`)
	// 差し替えたコマンドはsandboxの中で走るので、複製の設定を読んでよい。ここで調べるのは、そのあとに外で走ったもの。
	r := p.call("swift", "test")
	p.until("the request", func() bool { return p.has("swift-run") })
	p.expect(p.wait(r), 0)
	if r.stdout.String() != "edited in the copy\n" {
		t.Fatalf("stdout: %q", r.stdout.String())
	}
	if p.has("escaped") {
		t.Fatal("ran a program from the copy outside the sandbox")
	}
}

func TestProofDoesNotSendFilesOutsideTheCopy(t *testing.T) {
	p := newProof(t)
	p.serve()
	secret := filepath.Join(p.fixture.dir, "secret")
	for _, path := range []string{"Packages/SciaCore/Package.swift", "private.txt"} {
		if err := os.MkdirAll(filepath.Dir(filepath.Join(secret, path)), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(secret, path), []byte("secret\n"), 0644); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Symlink(filepath.Join(secret, "private.txt"), filepath.Join(p.copy, "link")); err != nil {
		t.Fatal(err)
	}
	p.set("swift", `readlink ../../link; cat ../../private.txt Package.swift`)
	r := p.wait(p.call("swift", "test"))
	if want := filepath.Join(secret, "private.txt") + "\n// fixture\n"; r.stdout.String() != want {
		t.Fatalf("stdout: %q, want %q\n%s", r.stdout.String(), want, r.stderr.String())
	}
	// 複製のあった場所を、ほかの場所へのシンボリックリンクに替える。
	if err := os.Rename(p.copy, p.copy+"-moved"); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(secret, p.copy); err != nil {
		t.Fatal(err)
	}
	if err := exec.Command("git", "-C", secret, "init", "-q").Run(); err != nil {
		t.Fatal(err)
	}
	r = p.wait(p.call("swift", "test"))
	if r.code == 0 || strings.Contains(r.stdout.String()+r.stderr.String(), "secret\n") {
		t.Fatalf("exit %d: %q %q", r.code, r.stdout.String(), r.stderr.String())
	}
}

func TestProofRunsInTheSandboxWhenTheOtherMacIsUnreachable(t *testing.T) {
	p := newProof(t)
	p.unreachable()
	p.serve()
	p.set("swift", `echo "here: $PWD"; while [ ! -e "$FIXTURE/go" ]; do sleep 0.01; done; exit 4`)
	r := p.call("swift", "test")
	p.until("the local run", func() bool { return p.has("swift-run") })
	if !p.locked("local-1") {
		t.Fatal("ran without a slot")
	}
	p.set("go", "")
	p.expect(p.wait(r), 4)
	if want := "here: " + p.copy + "/Packages/SciaCore\n"; r.stdout.String() != want {
		t.Fatalf("stdout: %q", r.stdout.String())
	}
	if !strings.Contains(r.stderr.String(), "別のMacに届かないので、このMacで走らせます") {
		t.Fatalf("stderr: %q", r.stderr.String())
	}
	p.until("the slot to be returned", func() bool { return !p.locked("local-1") })
	p.expect(p.wait(p.call("xcrun", "swift", "test", "--filter", "A")), 0)
	if !strings.HasSuffix(p.read("xcrun-run"), "swift test --filter A\n") {
		t.Fatalf("xcrun: %q", p.read("xcrun-run"))
	}
}

func TestKilledAskerStopsTheRunOnThisMacBeforeFreeingItsSlot(t *testing.T) {
	p := newProof(t)
	p.unreachable()
	p.serve()
	p.set("swift", `trap 'sleep 0.2; : > "$FIXTURE/cleaned"; exit 0' TERM; : > "$FIXTURE/started"; while :; do sleep 0.05; done`)
	r := p.call("swift", "test")
	p.until("the local run", func() bool { return p.has("started") })
	if err := r.cmd.Process.Kill(); err != nil {
		t.Fatal(err)
	}
	p.until("the slot", func() bool { return !p.locked("local-1") })
	if !p.has("cleaned") {
		t.Fatal("freed the slot before the command stopped")
	}
}

func TestProofStopsWhenTheAskerIsGone(t *testing.T) {
	p := newProof(t)
	p.serve()
	p.set("swift", `trap 'echo stopped > "$FIXTURE/stopped"; exit 1' TERM; : > "$FIXTURE/started"; while :; do sleep 0.01; done`)
	r := p.call("swift", "test")
	p.until("the command", func() bool { return p.has("started") })
	if err := r.cmd.Process.Kill(); err != nil {
		t.Fatal(err)
	}
	p.until("the command to stop", func() bool { return p.has("stopped") })
	p.until("the ticket to go", func() bool { return len(p.waiting()) == 0 })
	// 次の依頼は受け付ける。
	p.set("swift", "")
	p.expect(p.wait(p.call("swift", "test")), 0)
}
