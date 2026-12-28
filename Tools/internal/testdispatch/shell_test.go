package testdispatch

import (
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/agentshim"
	"strings"
	"testing"
)

// agentShell は、agentのシェルで使うコマンドを、共有の.gitに置く。
func (f fixture) agentShell() string {
	f.t.Helper()
	home := filepath.Join(f.root, ".git", agentshim.HomeName)
	bin := filepath.Join(home, agentshim.CommandsName)
	if err := os.MkdirAll(bin, 0755); err != nil {
		f.t.Fatal(err)
	}
	link := func(from, to string) {
		if err := os.Link(from, to); err != nil {
			f.t.Fatal(err)
		}
	}
	link(entryBinary, filepath.Join(home, agentshim.EntryName))
	link(workerBinary, filepath.Join(home, WorkerName))
	for _, name := range agentshim.ShellCommands {
		link(shimBinary, filepath.Join(bin, name))
	}
	return home
}

// typeIn は、agentのシェルで、dirに移って文面を打つ。
func (f fixture) typeIn(dir, text string) *run {
	f.t.Helper()
	bin := filepath.Join(f.root, ".git", agentshim.HomeName, agentshim.CommandsName)
	// Claude Codeのシェルの引数には、shell-snapshotsのパスが入る。テストを走らせたmakeは、その外にある。
	r := &run{cmd: exec.Command("/bin/sh", "-c", `PATH="$1:$PATH"; cd "$2" && eval "$3"`, "/shell-snapshots/", bin, filepath.Join(f.root, dir), text), done: make(chan struct{})}
	r.cmd.Env = f.env
	f.launch(r)
	return r
}
func (f fixture) typed(dir, text string) *run {
	f.t.Helper()
	return f.wait(f.typeIn(dir, text))
}

// agentのシェルでmake test-toolsを打つと、このパッケージのテストを起動したPATHに、本物の共有の.gitに置いたコマンドのフォルダーが入っている。
func TestTestsInTheAgentShellStayOutOfItsQueue(t *testing.T) {
	t.Parallel()
	shared := filepath.Join(t.TempDir(), ".git")
	bin := filepath.Join(shared, agentshim.HomeName, agentshim.CommandsName)
	if err := os.MkdirAll(bin, 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(shared, ConfigName), []byte(fixtureConfig), 0644); err != nil {
		t.Fatal(err)
	}
	test, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	cmd := exec.Command(test, "-test.run=^(TestRemoteCheckNeitherWaitsNorRunsHere|TestProofPassesOtherCallsToTheRealCommand)$")
	cmd.Env = append(os.Environ(), "PATH="+bin+":"+os.Getenv("PATH"))
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Errorf("%v: %s", err, out)
	}
	if exists(filepath.Join(shared, "scia-test-slots")) {
		t.Error("used the queue of the agent shell")
	}
}

func TestMakeInTheAgentShellRunsOnTheOtherMac(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.write("Makefile", "x:\n\techo $(WARNINGS) $(DERIVED_DATA)\n")
	f.set("make", `for goal; do case $goal in
proto) echo generated > Packages/SciaCore/Sources/a.txt;;
menu-editor) mkdir -p DerivedData; echo page > DerivedData/menu-editor.html;;
esac; done
echo "WARNINGS=$WARNINGS"`)
	f.expect(f.typed("", "make proto menu-editor"), 0)
	f.expect(f.typed("Packages", "make -C .. menu-editor"), 0)
	if data, _ := os.ReadFile(filepath.Join(f.root, "Packages/SciaCore/Sources/a.txt")); string(data) != "generated\n" {
		t.Fatalf("a.txt: %q", data)
	}
	if !exists(filepath.Join(f.root, "DerivedData/menu-editor.html")) {
		t.Fatal("did not receive the page")
	}
	r := f.typed("", "WARNINGS=error make -j 2 test-release SECOND='a b'")
	f.expect(r, 0)
	if r.stdout.String() != "WARNINGS=error\n" {
		t.Fatalf("stdout: %q", r.stdout.String())
	}
	copied := f.remote("quick-1")
	want := copied + " proto menu-editor\n" + copied + " menu-editor\n" + copied + " -j2 SECOND=a b test-release\n"
	if got := f.read("make-run"); got != want {
		t.Fatalf("make: %q, want %q", got, want)
	}
}

func TestMakeInTheAgentShellKeepsTheOrderOfTargets(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.set("make", `[ "$1" != lint ] || exit 3`)
	f.expect(f.typed("", "make generate check lint clean"), 3)
	want := f.root + " generate\n" + f.root + " --no-print-directory check-settings-compat\n" + f.remote("tree-1") + " check-here SIM=Scia Remote 1 ONLY=\n" + f.remote("quick-1") + " lint\n"
	if got := f.read("make-run"); got != want {
		t.Fatalf("make: %q, want %q", got, want)
	}
	// 直接は打たないターゲットは、前のターゲットも走らせない。
	r := f.typed("", "make generate test-on-sim")
	if r.code == 0 || !strings.Contains(r.stderr.String(), "make testを使ってください") || f.read("make-run") != want {
		t.Fatalf("exit %d: %s", r.code, r.stderr.String())
	}
}

func TestBuildsInTheAgentShellAreRefused(t *testing.T) {
	f := newFixture(t)
	home := f.agentShell()
	entry := filepath.Join(home, agentshim.EntryName)
	f.write("Packages/SciaCore/Sources/a.swift", `environment["SCIA_SEED"]`)
	copied := filepath.Join(f.dir, "copied")
	for _, name := range []string{"project.yml", "Packages/SciaCore/Package.swift"} {
		if err := os.MkdirAll(filepath.Dir(filepath.Join(copied, name)), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(copied, name), nil, 0644); err != nil {
			t.Fatal(err)
		}
	}
	for _, tc := range []struct{ dir, text, want string }{
		{"Packages/SciaCore", `SCIA_SEED='3 7' swift test --filter 'A|b c'`, entry + ` remote -- SCIA_SEED='3 7' swift test --filter 'A|b c'`},
		{"", `sh -c 'cd Packages/SciaCore; xcrun swift build'`, entry + " remote -- swift build"},
		{"", "swiftc a.swift b.swift", entry + " remote -- swiftc a.swift b.swift"},
		{"", "swift test --package-path " + copied + "/Packages/SciaCore", entry + " remote --root " + copied + " -- swift test --package-path " + copied + "/Packages/SciaCore"},
	} {
		r := f.typed(tc.dir, tc.text)
		if r.code == 0 || !strings.Contains(r.stderr.String(), "\n  "+tc.want+"\n") {
			t.Errorf("%s: exit %d: %s", tc.text, r.code, r.stderr.String())
		}
	}
	// makeの中で止めたときは、打ったmakeを出す。
	f.write("nested.mk", "all:\n\tswift build\n")
	r := f.typed("", "/usr/bin/make -f nested.mk all SIM='Scia 1'")
	if r.code == 0 || !strings.Contains(r.stderr.String(), "\n  "+entry+" remote -- make -f nested.mk all SIM='Scia 1'\n") {
		t.Errorf("exit %d: %s", r.code, r.stderr.String())
	}
	if f.has("swift-run") {
		t.Fatalf("ran swift: %s", f.read("swift-run"))
	}
	// 表示したものは、そのまま打てる。
	f.set("swift", `echo "$SCIA_SEED|$PWD"`)
	r = f.typed("Packages/SciaCore", entry+` remote -- SCIA_SEED='3 7' swift test --filter 'A|b c'`)
	f.expect(r, 0)
	if r.stdout.String() != "3 7|"+f.root+"/Packages/SciaCore\n" || f.read("swift-run") != "test --filter A|b c\n" {
		t.Fatalf("%q %q", r.stdout.String(), f.read("swift-run"))
	}
	f.expect(f.typed("", entry+" remote --root "+copied+" -- swift test --package-path "+copied+"/Packages/SciaCore"), 0)
	if exists(f.remote("quick-1.projects")) {
		t.Fatal("treated a copy of Scia as another project")
	}
}

func TestQueriesInTheAgentShellReachTheRealCommands(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.expect(f.typed("", "swift --version; swift package show-dependencies; xcrun simctl list; make generate; make -n lint; cd Packages; make lint"), 0)
	if exists(f.remote()) {
		t.Fatal("used the other Mac")
	}
	if got, want := f.read("swift-run"), "--version\npackage show-dependencies\n"; got != want {
		t.Fatalf("swift: %q", got)
	}
	if got, want := f.read("make-run"), f.root+" generate\n"+f.root+" -n lint\n"+f.root+"/Packages lint\n"; got != want {
		t.Fatalf("make: %q", got)
	}
}

func TestTargetsThatRunHereUseTheRealCommands(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.set("make", `[ "$1" != archive ] || swift build`)
	f.expect(f.typed("", "make archive"), 0)
	if f.read("swift-run") != "build\n" || exists(f.remote()) {
		t.Fatalf("swift: %q", f.read("swift-run"))
	}
	r := f.typed("", "SCIA_REMOTE_TEST=local make lint")
	if r.code == 0 || !strings.Contains(r.stderr.String(), "SCIA_REMOTE_TEST=local") || strings.Contains(f.read("make-run"), "lint") {
		t.Fatalf("exit %d: %s", r.code, r.stderr.String())
	}
}

func TestChecksOfEverythingRefuseVariables(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	for _, text := range []string{"make check SIM='Scia 1'", "make test WARNINGS=error", "make check-test SIM= X=1"} {
		if r := f.typed("", text); r.code == 0 || !strings.Contains(r.stderr.String(), "この変数は使えません") {
			t.Errorf("%s: exit %d: %s", text, r.code, r.stderr.String())
		}
	}
	if f.has("make-run") {
		t.Fatalf("ran make: %s", f.read("make-run"))
	}
	f.expect(f.typed("", "SIM=x make check; make test ONLY='A B' X=1"), 0)
	want := f.root + " --no-print-directory check-settings-compat\n" + f.remote("tree-1") + " check-here SIM=Scia Remote 1 ONLY=\n" + f.root + " ONLY=A B X=1 test\n"
	if got := f.read("make-run"); got != want {
		t.Fatalf("make: %q, want %q", got, want)
	}
}

func TestCloneUsesTheSettingsAndTheQueueOfTheOriginal(t *testing.T) {
	f := newFixture(t)
	home := f.agentShell()
	clone := filepath.Join(f.dir, "clone")
	f.git("clone", "-q", f.root, clone)
	f.expect(f.typed("../clone", "make lint"), 0)
	if got := f.read("make-run"); got != f.remote("quick-1")+" lint\n" {
		t.Fatalf("make: %q", got)
	}
	if !exists(filepath.Join(f.root, ".git/scia-test-slots/waiting/.seq")) || exists(filepath.Join(clone, ".git/scia-test-slots")) {
		t.Fatal("used a queue of the clone")
	}
	config := filepath.Join(filepath.Dir(home), ConfigName)
	if err := os.Remove(config); err != nil {
		t.Fatal(err)
	}
	r := f.typed("../clone", "make lint")
	if r.code == 0 || !strings.Contains(r.stderr.String(), config) || strings.Count(f.read("make-run"), "\n") != 1 {
		t.Fatalf("exit %d: %s", r.code, r.stderr.String())
	}
}

// このMacで走る回の中のmakeがもう一度順番を待つと、枠を持ったまま次の枠を待ち、2つの回が互いを待って止まる。
func TestRunsOnThisMacDoNotEnterAgain(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.unreachable()
	if err := os.Remove(filepath.Join(f.dir, "bin/make")); err != nil {
		t.Fatal(err)
	}
	f.write("Makefile", `check-settings-compat:
check-here:
	$(MAKE) --no-print-directory lint
	make test-core
lint test-core:
	swift build --product $@
`)
	// 2つの回が同時に枠を持つまで、どちらも終わらない。
	f.set("swift", `echo $PPID >> "$FIXTURE/builds"; while [ "$(wc -l < "$FIXTURE/builds")" -lt 2 ]; do sleep 0.01; done`)
	first, second := f.typeIn("", "make check"), f.typeIn("", "make check")
	f.expect(f.wait(first), 0)
	f.expect(f.wait(second), 0)
	if got := strings.Count(f.read("swift-run"), "build --product"); got != 4 {
		t.Fatalf("builds: %q", f.read("swift-run"))
	}
}
