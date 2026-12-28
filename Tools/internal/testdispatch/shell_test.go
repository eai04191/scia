package testdispatch

import (
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/remotejob"
	"slices"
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
	r := f.wait(f.typeIn(dir, text))
	f.settle()
	return r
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

func TestTargetsOutsideTheTableRunWhereTheirCommandsBelong(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	if err := os.Remove(filepath.Join(f.dir, "bin/make")); err != nil {
		t.Fatal(err)
	}
	f.write("Makefile", `generate:
	@echo generated
app: generate
	xcodebuild -showBuildSettings -scheme $(NAME)
	xcodebuild -scheme $(NAME) -derivedDataPath DerivedData -destination 'platform=macOS' -quiet build
report:
	$(MAKE) --no-print-directory measure
measure:
	cd Packages/SciaCore && swift run measure > "$(OUT)"
`)
	f.set("xcodebuild", `case "$*" in *" build") mkdir -p DerivedData/Build/Products/Debug; echo app > DerivedData/Build/Products/Debug/app;; esac`)
	r := f.typed("", "make app NAME='Mac app'")
	f.expect(r, 0)
	copied := f.remote("quick-1")
	want := f.root + " -showBuildSettings -scheme Mac app\n" + copied + " -scheme Mac app -derivedDataPath DerivedData -destination platform=macOS -quiet build\n"
	if got := f.read("xcodebuild-run"); got != want || !exists(filepath.Join(f.root, "DerivedData/Build/Products/Debug/app")) {
		t.Fatalf("xcodebuild: %q, want %q", got, want)
	}
	f.set("xcodebuild-run", "")
	f.expect(f.typed("Packages/SciaCore", "make -C ../.. app NAME='Mac app'"), 0)
	if got := f.read("xcodebuild-run"); got != want {
		t.Fatalf("xcodebuild: %q, want %q", got, want)
	}
	f.set("swift", `pwd >> "$FIXTURE/measured"; echo 3`)
	f.expect(f.typed("", "make generate report OUT=result.txt"), 0)
	if got, want := f.read("measured"), copied+"/Packages/SciaCore\n"; got != want || !exists(filepath.Join(f.root, "Packages/SciaCore/result.txt")) {
		t.Fatalf("measured in %q, want %q", got, want)
	}
}

func TestSelectedTestsKeepTheirArgumentsOnThisMac(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.set("power", "Now drawing from 'Battery Power'")
	script(t, filepath.Join(f.root, "Tools/run"), `[ "$*" != "sim acquire --wait 0" ] || echo "Scia 1 ready"`)
	f.write(remotejob.TestFiles+"/sheet.png", "earlier")
	f.expect(f.typed("", "make -k test ONLY=A DERIVED_DATA=DerivedData/other SIM="), 0)
	if got, want := f.read("make-run"), f.root+" --no-print-directory test-here SIM=Scia 1 -k DERIVED_DATA=DerivedData/other ONLY=A\n"; got != want {
		t.Fatalf("make: %q, want %q", got, want)
	}
	if exists(filepath.Join(f.root, remotejob.TestFiles)) {
		t.Error("left the files of the previous tests")
	}
}

// コンパイルキャッシュを使うかを途中で変えると、全部コンパイルし直しになる。
func TestBuildsOfOneRequestOnThisMacShareTheirSettings(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.set("power", "Now drawing from 'Battery Power'")
	f.copyMakefile()
	script(t, filepath.Join(f.root, "Tools/run"), `case "$1 $2" in
"step-time run") shift 3; exec "$@" ;;
"sim acquire") echo "Scia 1 ready" ;;
esac`)
	script(t, filepath.Join(f.dir, "bin/make"), `exec /usr/bin/make --dry-run "$@" >> "$FIXTURE/commands"`)
	f.expect(f.typed("", "make check-test"), 0)
	settings := regexp.MustCompile(`SCIA_COMPILATION_CACHE=\w+`).FindAllString(f.read("commands"), -1)
	if len(settings) < 3 || len(slices.Compact(settings)) != 1 {
		t.Fatalf("settings of the builds: %q\n%s", settings, f.read("commands"))
	}
}

// Makefileが入口を呼ぶ形を、agentのシェルで直接打つと、makeで打ったときと同じに扱う。
func TestTestsAskedOfTheEntryAreNotCompiledHere(t *testing.T) {
	t.Parallel()
	for _, tc := range []struct {
		args string
		// 手元で走るxcodebuildと、別のMacで走るmake
		here, there string
	}{
		{"dispatch test 'Scia 1' ''", "test-without-building -only-testing:A", ""},
		{"dispatch test '' A", "", "ONLY=A SIM=Scia Remote 1 test-here"},
		{"dispatch check-test 'Scia 1' ''", "test-without-building -only-testing:A", "check-here SIM=Scia Remote 1 ONLY="},
		{"remote-build -- make check-test SIM='Scia 1'", "test-without-building -only-testing:A", "check-here SIM=Scia Remote 1 ONLY="},
	} {
		t.Run(tc.args, func(t *testing.T) {
			f := newFixture(t)
			home := f.agentShell()
			f.set("make", `case "$PWD" in "$FIXTURE/home/"*) mkdir -p DerivedData/checked DerivedData/Logs/Test/run.xcresult $products/Scia.app; cp project.yml $products/Scia.app/Info.plist; return ;; esac
`+localTest)
			f.set("xcodebuild", compile)
			// 差し替えるコマンドのないシェルでも、共有の.gitの入口を使うのはagentだけ。
			installed := &run{cmd: exec.Command("/bin/sh", "-c", "exec '"+home+"/"+agentshim.EntryName+"' "+tc.args), done: make(chan struct{})}
			installed.cmd.Dir, installed.cmd.Env = f.root, f.env
			for name, start := range map[string]func() *run{
				"entry of the worktree": func() *run { return f.typeIn("", `"$FIXTURE_BINARIES/test-dispatch" `+tc.args) },
				"installed entry":       func() *run { f.launch(installed); return installed },
			} {
				lend(f, "Scia 1")
				if strings.HasPrefix(tc.args, "dispatch test ''") {
					if err := os.RemoveAll(filepath.Join(f.root, ".git/sim-locks")); err != nil {
						t.Fatal(err)
					}
				}
				f.set("make-run", "")
				f.set("xcodebuild-run", "")
				f.expect(f.wait(start()), 0)
				f.settle()
				here := ""
				for _, line := range strings.Split(f.read("xcodebuild-run"), "\n") {
					if strings.HasPrefix(line, f.root+" ") {
						here += line
					}
				}
				if (here != "") != (tc.here != "") || !strings.HasSuffix(here, tc.here) {
					t.Errorf("%s: xcodebuild on this Mac: %q", name, here)
				}
				if tc.there != "" && !strings.Contains(f.read("make-run"), f.remote("tree-1")+" "+tc.there+"\n") {
					t.Errorf("%s: make: %s", name, f.read("make-run"))
				}
			}
		})
	}
}

// make check-testを分けて走らせても、remote-buildに渡したものは、どちらのビルドにも送る。
func TestFilesGivenToRemoteBuildAreSentForBothPartsOfCheckTest(t *testing.T) {
	t.Parallel()
	const received = `case "$PWD" in "$FIXTURE/home/"*) for goal in check-here test-here build-for-testing; do case " $* " in *" $goal "*) echo "$(cat DerivedData/input) $goal" >> "$FIXTURE/received" ;; esac; done ;; esac
`
	for args, want := range map[string]string{
		"SIM='Scia 1'": "input check-here\ninput build-for-testing\n",
		"ONLY=A":       "input check-here\ninput test-here\n",
	} {
		t.Run(args, func(t *testing.T) {
			f := newFixture(t)
			f.agentShell()
			if strings.HasPrefix(args, "SIM") {
				lend(f, "Scia 1")
			}
			f.write("DerivedData/input", "input")
			f.set("make", received+`case "$PWD" in "$FIXTURE/home/"*) mkdir -p DerivedData/checked DerivedData/Logs/Test/run.xcresult $products/Scia.app; cp project.yml $products/Scia.app/Info.plist; return ;; esac
`+localTest)
			f.set("xcodebuild", received+compile)
			f.expect(f.typed("", `"$FIXTURE_BINARIES/test-dispatch" remote-build --include DerivedData/input -- make check-test `+args), 0)
			if got := f.read("received"); got != want {
				t.Errorf("%q, want %q", got, want)
			}
		})
	}
}

func TestSimulatorIsAskedOfTheEntryOnlyInTheTerminal(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	if r := f.typed("", `"$FIXTURE_BINARIES/test-dispatch" dispatch check 'Scia 1' ''`); r.code == 0 || f.has("make-run") || !strings.Contains(r.stderr.String(), "この変数は使えません") {
		t.Errorf("exit %d, make: %s, stderr: %s", r.code, f.read("make-run"), r.stderr.String())
	}
	// ユーザーのターミナルでは、手元の端末で走る。
	f.expect(f.run("", "dispatch", "test", "Scia 1", ""), 0)
	if got, want := f.read("make-run"), f.root+" --no-print-directory test-here SIM=Scia 1 ONLY=\n"; got != want {
		t.Errorf("make: %q, want %q", got, want)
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
	f.expect(f.typed("", "SIM=x make check"), 0)
	want := f.root + " --no-print-directory check-settings-compat\n" + f.remote("tree-1") + " check-here SIM=Scia Remote 1 ONLY=\n"
	if got := f.read("make-run"); got != want {
		t.Fatalf("make: %q, want %q", got, want)
	}
}

func TestCloneUsesTheSettingsAndTheQueueOfTheOriginal(t *testing.T) {
	f := newFixture(t)
	home := f.agentShell()
	clone := filepath.Join(f.dir, "clone")
	f.git("clone", "-q", f.root, clone)
	f.write("../clone/Scia.xcodeproj/project.pbxproj", "")
	f.expect(f.typed("../clone", "make lint"), 0)
	if got := f.read("make-run"); got != f.remote("quick-1")+" lint\n" {
		t.Fatalf("make: %q", got)
	}
	if !exists(filepath.Join(f.root, ".git/scia-test-slots/waiting/.seq")) || exists(filepath.Join(clone, ".git/scia-test-slots")) {
		t.Fatal("used a queue of the clone")
	}
	// 複製の入口で打っても、中のxcodebuildまで、元の設定で別のMacへ送る。
	lend(f, "Scia 1")
	entry := "SCIA_TOOLS_ROOT='" + clone + "' '" + entryBinary + "' "
	f.set("make", localTest)
	f.set("xcodebuild", compile)
	for _, text := range []string{"remote-build -- xcodebuild -scheme S -derivedDataPath DerivedData build-for-testing", "make test SIM='Scia 1'"} {
		f.set("xcodebuild-run", "")
		f.expect(f.typed("../clone", entry+text), 0)
		if got := f.read("xcodebuild-run"); !strings.HasPrefix(got, f.remote("quick-1")+" ") || strings.Count(got, "build-for-testing") != 1 {
			t.Errorf("%s: xcodebuild: %q", text, got)
		}
	}
	// このMacだけで走らせる指定は、中のコマンドに付けても断る。
	for _, text := range []string{"SCIA_REMOTE_TEST=local xcodebuild", "sh -c 'SCIA_REMOTE_TEST=local xcodebuild \"$@\"' sh"} {
		f.set("xcodebuild-run", "")
		r := f.typed("../clone", entry+"remote-build -- "+text+" -scheme S -derivedDataPath DerivedData build")
		if r.code == 0 || f.read("xcodebuild-run") != "" || !strings.Contains(r.stderr.String(), "SCIA_REMOTE_TEST=local") {
			t.Errorf("%s: exit %d, xcodebuild: %q, stderr: %s", text, r.code, f.read("xcodebuild-run"), r.stderr.String())
		}
	}
	f.set("make", "")
	f.set("make-run", "")
	config := filepath.Join(filepath.Dir(home), ConfigName)
	if err := os.Remove(config); err != nil {
		t.Fatal(err)
	}
	r := f.typed("../clone", "make lint")
	if r.code == 0 || !strings.Contains(r.stderr.String(), config) || f.read("make-run") != "" {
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
	f.git("add", ".")
	f.git("commit", "-qm", "Makefile")
	f.git("worktree", "add", "-q", "../second")
	// 2つの回が同時に枠を持つまで、どちらも終わらない。
	f.set("swift", `echo $PPID >> "$FIXTURE/builds"; while [ "$(wc -l < "$FIXTURE/builds")" -lt 2 ]; do sleep 0.01; done`)
	first, second := f.typeIn("", "make check"), f.typeIn("../second", "make check")
	f.expect(f.wait(first), 0)
	f.expect(f.wait(second), 0)
	if got := strings.Count(f.read("swift-run"), "build --product"); got != 4 {
		t.Fatalf("builds: %q", f.read("swift-run"))
	}
}
