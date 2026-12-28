package testdispatch

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/remotejob"
	"slices"
	"strings"
	"testing"
	"time"
)

const products = "DerivedData/Build/Products/Debug-iphonesimulator"

// built は、手元のアプリをビルドした中身を返す。アプリがなければ空を返す。
func (f fixture) built() string {
	data, _ := os.ReadFile(filepath.Join(f.root, products, "Scia.app/Info.plist"))
	return string(data)
}

func TestAppIsReceivedOnlyFromASuccessfulBuild(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.expect(f.typed("", "make build"), 0)
	if f.built() != "name: Scia\n" {
		t.Fatalf("app: %q", f.built())
	}
	f.write("project.yml", "name: broken\n")
	f.set("make", "exit 2")
	f.expect(f.typed("", "make build"), 2)
	if f.built() != "name: Scia\n" {
		t.Fatalf("app: %q", f.built())
	}
	// ビルドが通っても、アプリを受け取れなければ失敗にする。
	f.set("make", "rm -r $products/Scia.app")
	r := f.typed("", "make build")
	if f.expect(r, 1); !strings.Contains(r.stderr.String(), "受け取るものが作られていません") {
		t.Fatalf("stderr: %s", r.stderr.String())
	}
	f.set("make", "")
	f.expect(f.typed("", "make warnings DERIVED_DATA=DerivedData"), 0)
	if f.built() != "name: broken\n" {
		t.Fatalf("app: %q", f.built())
	}
}

func TestAppIsReceivedWithTheFolderAroundIt(t *testing.T) {
	f := newFixture(t)
	f.set("make", "echo log > DerivedData/Build/log")
	r := f.run("", "remote", "--output", "DerivedData/Build", "--output", "DerivedData/a[1]", "--", "sh", "-c", "make build; echo x > 'DerivedData/a[1]'")
	f.expect(r, 0)
	r = f.run("", "remote", "--output", "DerivedData/Build", "--", "make", "build")
	f.expect(r, 0)
	for _, path := range []string{"DerivedData/Build/log", "DerivedData/a[1]", products + "/Scia.app/Info.plist"} {
		if !exists(filepath.Join(f.root, path)) {
			t.Errorf("did not receive %s: %s", path, r.stderr.String())
		}
	}
}

func TestAppsLeftByKilledRequestsAreRemoved(t *testing.T) {
	f := newFixture(t)
	abandoned, arriving := filepath.Join(f.root, "DerivedData/.incoming-abandoned"), filepath.Join(f.root, "DerivedData/.incoming-arriving")
	f.write("DerivedData/.incoming-abandoned/Scia.app/Info.plist", "")
	f.write("DerivedData/.incoming-arriving/Scia.app/Info.plist", "")
	old := time.Now().Add(-25 * time.Hour)
	if err := os.Chtimes(abandoned, old, old); err != nil {
		t.Fatal(err)
	}
	f.expect(f.run("", "remote", "--", "make", "build"), 0)
	if exists(abandoned) || !exists(arriving) || f.built() == "" {
		t.Fatalf("abandoned: %v, arriving: %v, app: %q", exists(abandoned), exists(arriving), f.built())
	}
}

func TestCopiesOutsideTheRepositoryAreBuiltLikeAWorktree(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	for _, dir := range []string{"../copy", "DerivedData/copy"} {
		if out, err := exec.Command("git", "-C", f.root, "checkout-index", "-a", "--prefix="+filepath.Join(f.root, dir)+"/").CombinedOutput(); err != nil {
			t.Fatalf("%v: %s", err, out)
		}
		copied := f
		copied.root = filepath.Join(f.root, dir)
		copied.write("project.yml", "name: copy in "+dir+"\n")
		f.expect(f.typed(dir, "make build"), 0)
		if got := copied.built(); got != "name: copy in "+dir+"\n" {
			t.Errorf("%s: %q", dir, got)
		}
	}
	if f.built() != "" {
		t.Errorf("wrote the app to the worktree: %q", f.built())
	}
}

func TestEarlierBuildDoesNotReplaceTheAppOfALaterOne(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.set("make", `[ "$(cat project.yml)" != "name: Scia" ] || { : > "$FIXTURE/started"; while [ ! -e "$FIXTURE/go" ]; do sleep 0.01; done; }`)
	earlier := f.typeIn("", "make build")
	f.until("the earlier build", func() bool { return f.has("started") })
	f.write("project.yml", "name: later\n")
	f.expect(f.typed("", "make build"), 0)
	f.set("go", "")
	f.expect(f.wait(earlier), 0)
	if f.built() != "name: later\n" || !strings.Contains(earlier.stderr.String(), "あとに頼んだビルドの結果がある") || strings.Contains(earlier.stderr.String(), "受け取りました") {
		t.Fatalf("app: %q, stderr: %s", f.built(), earlier.stderr.String())
	}
}

// このMacで走るビルドは、頼んだ時刻より新しい日時のファイルを書き続ける。
func TestBuildOnThisMacDoesNotReplaceTheAppOfALaterRequest(t *testing.T) {
	t.Parallel()
	for _, command := range []string{"make build", "make check"} {
		t.Run(command, func(t *testing.T) {
			f := newFixture(t)
			f.agentShell()
			f.set("power", "Now drawing from 'Battery Power'")
			f.set("make", `case "$PWD $*" in "$FIXTURE/root build" | "$FIXTURE/root "*check-here) : > "$FIXTURE/started"; while [ ! -e "$FIXTURE/go" ]; do sleep 0.01; done
rm -rf $products/Scia.app; mkdir -p $products/Scia.app DerivedData/checked; echo earlier > $products/Scia.app/Info.plist ;; esac`)
			earlier := f.typeIn("", command)
			f.until("the build on this Mac", func() bool { return f.has("started") })
			if err := os.Remove(filepath.Join(f.dir, "power")); err != nil {
				t.Fatal(err)
			}
			f.write("project.yml", "name: later\n")
			later := f.typeIn("", "make build")
			f.until("the later build", func() bool { return strings.Contains(f.read("make-run"), f.remote("quick-1")) })
			f.set("go", "")
			f.expect(f.wait(earlier), 0)
			f.expect(f.wait(later), 0)
			if f.built() != "name: later\n" || !strings.Contains(later.stderr.String(), "アプリを受け取りました") {
				t.Fatalf("app: %q, stderr: %s", f.built(), later.stderr.String())
			}
		})
	}
}

func TestEveryPlaceOfTheProductsIsLocked(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	const strict = "DerivedData/release-strict"
	app := filepath.Join(f.root, strict, "Build/Products/Release-iphonesimulator/Scia.app")
	f.set("make", "mkdir -p "+strict+"/Build/Products/Release-iphonesimulator/Scia.app; touch "+strict+"/Build/Products/Release-iphonesimulator/Scia.app/Info.plist")
	lock, err := remotejob.LockProducts(t.Context(), filepath.Join(f.root, strict), io.Discard)
	if err != nil {
		t.Fatal(err)
	}
	build := f.typeIn("", "make build build-release-strict")
	f.until("waiting for the build in the other place", func() bool { return strings.Contains(build.stderr.String(), "終わるのを待ちます") })
	if exists(app) {
		t.Error("replaced a product that another build is writing")
	}
	if err := lock.Close(); err != nil {
		t.Fatal(err)
	}
	f.expect(f.wait(build), 0)
	if !exists(app) || f.built() == "" {
		t.Error("did not receive the products")
	}
}

func TestTargetsThatReadABuildAreBuiltInTheSameRequest(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.expect(f.typed("", "make -j4 check-strings"), 0)
	f.expect(f.typed("", "make build index-lint"), 0)
	copied := f.remote("quick-1")
	if got, want := f.read("make-run"), copied+" build check-strings\n"+copied+" build index-lint\n"; got != want {
		t.Fatalf("make: %q, want %q", got, want)
	}
}

// コンパイルキャッシュから戻したファイルのインデックスは、前の中身のまま残る。
func TestIndexIsReadOnlyFromBuildsThatCompileEverything(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.write("Config/Cache.xcconfig", "")
	entry := filepath.Join(f.root, ".git/scia-agent/test-dispatch")
	for _, c := range []struct {
		command, copied string
		cached          bool
	}{
		{"make build", "quick-1", true}, {"make index-lint", "quick-1", false}, {"make check-strings", "quick-1", true},
		{entry + " remote -- sh -c 'make build && make index-lint'", "quick-1", false},
		{"make check", "tree-1", false},
	} {
		f.expect(f.typed("", c.command), 0)
		settings, err := os.ReadFile(f.remote(c.copied + "/Config/CacheLocal.xcconfig"))
		if err != nil {
			t.Fatal(err)
		}
		if cached := !strings.Contains(string(settings), "COMPILATION_CACHE_ENABLE_CACHING[config=Debug] = NO"); cached != c.cached {
			t.Errorf("%s: %s", c.command, settings)
		}
	}
}

func TestSelectedTestsRunOnASimulatorOfTheOtherMac(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	lend(f, "Scia 1")
	tests := `[ "$1" = test-here ] || return 0
mkdir -p DerivedData/Logs/Test/run.xcresult "$FIXTURE/container/tmp/TestScratch-1" $products/Scia.app
cp project.yml $products/Scia.app/Info.plist
echo "print from a test"
`
	written := `echo sheet > "$FIXTURE/container/tmp/sheet.png"; echo x > "$FIXTURE/container/tmp/TestScratch-1/x"; `
	f.set("make", strings.Replace(tests, `"$1"`, `"$3"`, 1)+written)
	old := filepath.Join(f.dir, "container/tmp/old")
	if err := os.MkdirAll(filepath.Dir(old), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(old, nil, 0644); err != nil {
		t.Fatal(err)
	}
	hourAgo := time.Now().Add(-time.Hour)
	if err := os.Chtimes(old, hourAgo, hourAgo); err != nil {
		t.Fatal(err)
	}
	r := f.typed("", "make test ONLY='A B'")
	f.expect(r, 0)
	if got, want := f.read("make-run"), f.remote("tree-1")+" ONLY=A B SIM=Scia Remote 1 test-here\n"; got != want {
		t.Fatalf("make: %q, want %q", got, want)
	}
	if !strings.Contains(r.stdout.String(), "print from a test\n") || !strings.Contains(r.stderr.String(), "Scia Remote 1") {
		t.Fatalf("stdout: %s, stderr: %s", r.stdout.String(), r.stderr.String())
	}
	if f.built() == "" || !exists(filepath.Join(f.root, "DerivedData/Logs/Test/run.xcresult")) {
		t.Fatal("did not receive the app or the result")
	}
	files, _ := os.ReadDir(filepath.Join(f.root, remotejob.TestFiles))
	if len(files) != 1 || files[0].Name() != "sheet.png" {
		t.Fatalf("test files: %v", files)
	}
	if exists(filepath.Join(f.root, ".git/scia-check")) {
		t.Fatal("recorded a stamp for selected tests")
	}
	// 手元の端末で走らせた回のファイルは、端末の中に残る。
	f.set("make", "")
	f.expect(f.typed("", "make test ONLY=A SIM='Scia 1'"), 0)
	if exists(filepath.Join(f.root, remotejob.TestFiles)) {
		t.Fatal("left the files of the previous tests")
	}

	// テストが落ちた回でも、アプリは今の中身のもの。ビルドが落ちた回は、前のアプリを残す。
	f.write("project.yml", "name: failing test\n")
	f.set("make", strings.Replace(tests, `"$1"`, `"$3"`, 1)+`echo; echo "Testing started"; exit 2`)
	f.expect(f.typed("", "make test ONLY=A"), 2)
	if f.built() != "name: failing test\n" || exists(filepath.Join(f.root, remotejob.TestFiles)) {
		t.Fatalf("app: %q", f.built())
	}
	f.write("project.yml", "name: failing build\n")
	f.set("make", strings.Replace(tests, `"$1"`, `"$3"`, 1)+`exit 2`)
	f.expect(f.typed("", "make test ONLY=A"), 2)
	if f.built() != "name: failing test\n" {
		t.Fatalf("app: %q", f.built())
	}
}

// lend は、手元の端末を、このworktreeが借りている状態にする。
func lend(f fixture, sim string) {
	f.t.Helper()
	f.write(filepath.Join(".git/sim-locks", sim+".lease"), fmt.Sprintf("%d %s\n", time.Now().Unix(), f.root))
}

// 手元の端末で走らせるmake。本物のMakefileと同じく、testとcheck-testは入口を通ってからtest-hereなどを走らせる。どこで走ったかは、偽のxcodebuildがxcodebuild-runに書く。
const localTest = `for word in "$@"; do case "$word" in SIM=*) SIM=${word#*=} ;; ONLY=*) ONLY=${word#*=} ;; esac; done
case " $* " in
*" test "*) "$FIXTURE_BINARIES/test-dispatch" dispatch test "$SIM" "$ONLY" ;;
*" check-test "*) "$FIXTURE_BINARIES/test-dispatch" dispatch check-test "$SIM" "$ONLY" ;;
*" test-here "*)
"$FIXTURE_TEST" fixture-tree > "$FIXTURE/tree-before"
xcodebuild -scheme test -destination "platform=iOS Simulator,id=PAD" -derivedDataPath DerivedData -resultBundlePath DerivedData/r.xcresult test -only-testing:A
status=$?; "$FIXTURE_TEST" fixture-tree > "$FIXTURE/tree-after"; exit $status ;;
esac`

const compile = `case "$*" in *build-for-testing*) mkdir -p "$PWD/DerivedData/Build/Products/Debug-iphonesimulator/Scia.app"
cp project.yml DerivedData/Build/Products/Debug-iphonesimulator/Scia.app/Info.plist
echo object > DerivedData/Build/Products/Debug-iphonesimulator/a.o; cp project.yml DerivedData/Build/Products/a.xctestrun ;; esac`

func TestTestsOnABorrowedPadAreOnlyCompiledOnTheOtherMac(t *testing.T) {
	f := newFixture(t)
	entry := filepath.Join(f.agentShell(), agentshim.EntryName)
	lend(f, "Scia iPad 1")
	f.set("make", localTest)
	f.set("xcodebuild", compile)
	f.expect(f.typed("", "make ONLY=A test"), 0)
	remote, tail := f.remote("quick-1"), " -derivedDataPath DerivedData"
	want := remote + " -scheme test -destination generic/platform=iOS Simulator" + tail + " build-for-testing ARCHS=arm64\n" +
		f.root + " -scheme test -destination platform=iOS Simulator,id=PAD" + tail + " -resultBundlePath DerivedData/r.xcresult test-without-building -only-testing:A\n"
	if got := f.read("xcodebuild-run"); got != want {
		t.Fatalf("xcodebuild: %q, want %q", got, want)
	}
	// 生成物のScia.xcodeprojは送られないので、別のMacで作る。
	if got, want := f.read("make-run"), f.root+" ONLY=A test\n"+f.root+" --no-print-directory test-here SIM= ONLY=A\n"+remote+" -C "+remote+" --no-print-directory generate\n"; got != want {
		t.Fatalf("make: %q, want %q", got, want)
	}
	if f.built() != "name: Scia\n" || !exists(filepath.Join(f.root, "DerivedData/Build/Products/a.xctestrun")) || exists(filepath.Join(f.root, products, "a.o")) {
		t.Fatalf("app: %q", f.built())
	}

	// remote-buildの中で呼ばれても変わらない。
	f.set("xcodebuild-run", "")
	f.expect(f.typed("", entry+" remote-build -- sh -c 'make ONLY=A test'"), 0)
	if got := f.read("xcodebuild-run"); got != want {
		t.Fatalf("xcodebuild: %q, want %q", got, want)
	}

	// ビルドが落ちたら、テストは走らせない。
	f.set("xcodebuild", "exit 65")
	f.expect(f.typed("", "make ONLY=A test"), 65)
	if strings.Count(f.read("xcodebuild-run"), "test-without-building") != 1 {
		t.Fatalf("xcodebuild: %q", f.read("xcodebuild-run"))
	}
}

func TestRemoteBuildCatchesTheBuildsInItsCommand(t *testing.T) {
	f := newFixture(t)
	entry := filepath.Join(f.agentShell(), agentshim.EntryName)
	f.set("xcodebuild", compile)
	const build = " -scheme S -derivedDataPath DerivedData build-for-testing"
	for _, command := range []string{filepath.Join(f.dir, "bin/xcodebuild") + build, "xcrun -sdk macosx xcodebuild" + build, "sh -c 'xcodebuild" + build + "'"} {
		f.set("xcodebuild-run", "")
		f.expect(f.typed("", entry+" remote-build -- "+command), 0)
		if got, want := f.read("xcodebuild-run"), f.remote("quick-1")+build+"\n"; got != want {
			t.Errorf("%s: %q, want %q", command, got, want)
		}
	}
	// パッケージのフォルダーには、Makefileがない。
	f.write("Packages/SciaCore/project.yml", "")
	f.set("make-run", "")
	f.expect(f.typed("Packages/SciaCore", entry+" remote-build -- xcodebuild"+build), 0)
	if got, want := f.read("make-run"), f.remote("quick-1")+"/Packages/SciaCore -C "+f.remote("quick-1")+" --no-print-directory generate\n"; got != want {
		t.Errorf("make: %q, want %q", got, want)
	}
	// xcodebuildのほかのビルドは、agentのシェルで打ったときと同じ扱いにする。
	r := f.typed("", entry+" remote-build -- sh -c 'swift build'")
	if r.code == 0 || f.has("swift-run") || !strings.Contains(r.stderr.String(), entry+" remote -- swift build\n") {
		t.Errorf("exit %d: %s", r.code, r.stderr.String())
	}
	f.set("make-run", "")
	f.expect(f.typed("", entry+" remote-build -- sh -c 'make lint'"), 0)
	if got, want := f.read("make-run"), f.remote("quick-1")+" lint\n"; got != want {
		t.Errorf("make: %q, want %q", got, want)
	}
}

// 短いものの作業コピーは、どのworktreeのビルドにも使う。
func TestProductsLeftByOtherRequestsAreNotReceived(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.git("worktree", "add", "-q", "../other")
	defer f.occupy("quick-2")()
	const build = "remote-build -- xcodebuild -scheme S -derivedDataPath DerivedData "
	received := func(dir string) string {
		t.Helper()
		var found []string
		for _, pattern := range []string{"*", "Scia.app/PlugIns/*"} {
			paths, err := filepath.Glob(filepath.Join(f.root, dir, products, pattern))
			if err != nil {
				t.Fatal(err)
			}
			for _, path := range paths {
				found = append(found, filepath.Base(path))
			}
		}
		return strings.Join(found, " ")
	}
	// テストのビルドは、テストをアプリの中に入れる。
	f.set("xcodebuild", compile+"\nmkdir -p "+products+"/Scia.app/PlugIns/SciaTests.xctest "+products+"/ShareExtension.appex; touch "+products+"/ShareExtension.appex/Info.plist")
	f.expect(f.run("", strings.Fields(build+"build-for-testing")...), 0)
	if got, want := received(""), "Scia.app ShareExtension.appex SciaTests.xctest"; got != want {
		t.Fatalf("received %q, want %q", got, want)
	}
	f.expect(f.typed("../other", "make build"), 0)
	if got := received("../other"); got != "Scia.app" {
		t.Errorf("make build received %q", got)
	}
	// アプリを含まないschemeのビルド
	f.set("xcodebuild", "mkdir -p "+products+"/SciaCore.bundle")
	if err := os.RemoveAll(filepath.Join(f.root, "../other/DerivedData")); err != nil {
		t.Fatal(err)
	}
	f.expect(f.run("../other", strings.Fields(build+"build")...), 0)
	if got := received("../other"); got != "SciaCore.bundle" {
		t.Errorf("remote-build received %q", got)
	}
}

func TestEarlierBuildForTestingDoesNotMixWithALaterOne(t *testing.T) {
	f := newFixture(t)
	f.set("xcodebuild", `if grep -qx 'name: Scia' project.yml; then : > "$FIXTURE/started"; while [ ! -e "$FIXTURE/go" ]; do sleep 0.01; done; fi
`+compile)
	words := []string{"remote-build", "--", "xcodebuild", "-destination", "platform=iOS Simulator,id=PAD", "-derivedDataPath", "DerivedData", "build-for-testing"}
	earlier := f.start("", words...)
	f.until("the earlier build", func() bool { return f.has("started") })
	f.write("project.yml", "name: later\n")
	f.expect(f.run("", words...), 0)
	f.set("go", "")
	f.wait(earlier)
	run, _ := os.ReadFile(filepath.Join(f.root, "DerivedData/Build/Products/a.xctestrun"))
	if earlier.code == 0 || f.built() != "name: later\n" || string(run) != "name: later\n" {
		t.Fatalf("exit %d, app: %q, tests: %q, stderr: %s", earlier.code, f.built(), run, earlier.stderr.String())
	}
}

func TestLocalCompileWhenTheOtherMacIsUnavailable(t *testing.T) {
	f := newFixture(t)
	entry := filepath.Join(f.agentShell(), agentshim.EntryName)
	f.set("power", "Now drawing from 'Battery Power'")
	f.set("xcodebuild", compile)
	r := f.run("", "remote-build", "--", "xcodebuild", "-destination", "id=PHONE", "-derivedDataPath", "DerivedData", "test")
	f.expect(r, 0)
	arguments := f.root + " -destination id=PHONE -derivedDataPath DerivedData "
	if got, want := f.read("xcodebuild-run"), arguments+"build-for-testing\n"+arguments+"test-without-building\n"; got != want {
		t.Fatalf("xcodebuild: %q, want %q", got, want)
	}
	if !strings.Contains(r.stderr.String(), "このMacで走らせます") {
		t.Fatalf("stderr: %s", r.stderr.String())
	}

	// 丸ごとこのMacで走らせると決めたmakeの中のxcodebuildは枠をもう1つ取らない。通った記録も、remote-buildが送った中身ではなく、今の中身に付ける。
	f.set("make", `xcodebuild -scheme S -derivedDataPath DerivedData build && echo "route: $`+remotejob.RouteVariable+`" > "$FIXTURE/seen"`)
	r = f.typed("", entry+" remote-build -- sh -c 'make build'")
	f.expect(r, 0)
	if strings.Count(r.stderr.String(), "このMacで走らせます") != 1 || f.read("seen") != "route: \n" {
		t.Fatalf("%q, stderr: %s", f.read("seen"), r.stderr.String())
	}
}

func TestRemoteBuildRefusesWhatItCannotReceive(t *testing.T) {
	f := newFixture(t)
	for _, words := range [][]string{
		{"xcodebuild", "-scheme", "S", "build"},
		{"xcodebuild", "-scheme", "S", "-derivedDataPath", "Packages", "build"},
		{"xcodebuild", "-scheme", "S", "-derivedDataPath", "DerivedData", "archive"},
		{"xcodebuild", "-destination", "id=UNKNOWN", "-derivedDataPath", "DerivedData", "test"},
	} {
		if r := f.run("", append([]string{"remote-build", "--"}, words...)...); r.code == 0 || f.has("xcodebuild-run") {
			t.Errorf("%v: exit %d, %s", words, r.code, f.read("xcodebuild-run"))
		}
	}
	// テストは手元で走るので、別のMacで作るプロジェクトだけでは足りない。
	if err := os.RemoveAll(filepath.Join(f.root, "Scia.xcodeproj")); err != nil {
		t.Fatal(err)
	}
	for _, project := range [][]string{{"-project", "Scia.xcodeproj"}, nil} {
		words := slices.Concat([]string{"remote-build", "--", "xcodebuild"}, project, []string{"-destination", "id=PHONE", "-derivedDataPath", "DerivedData", "test"})
		if r := f.run("", words...); r.code == 0 || f.has("xcodebuild-run") || !strings.Contains(r.stderr.String(), "make generate") {
			t.Errorf("%v: exit %d, %s", project, r.code, r.stderr.String())
		}
	}
	f.expect(f.run("", "remote-build", "--", "xcodebuild", "-scheme", "S", "-showBuildSettings"), 0)
	if got, want := f.read("xcodebuild-run"), f.root+" -scheme S -showBuildSettings\n"; got != want {
		t.Fatalf("xcodebuild: %q, want %q", got, want)
	}
}

// 変数の入った文面を読むhookは、どこのプロジェクトかが分からないまま、remote-buildで頼むように案内する。
func TestProjectThatIsNotSentIsRefused(t *testing.T) {
	f := newFixture(t)
	entry := filepath.Join(f.agentShell(), agentshim.EntryName)
	f.set("xcodebuild", "mkdir -p DerivedData/Build/Products/Debug; touch DerivedData/Build/Products/Debug/tool")
	outside := filepath.Join(f.dir, "outside")
	if err := os.MkdirAll(filepath.Join(outside, "App.xcodeproj"), 0755); err != nil {
		t.Fatal(err)
	}
	r := f.typed("", "S="+f.dir+"; "+entry+" remote-build -- xcodebuild -project $S/outside/App.xcodeproj -scheme App -destination platform=macOS build")
	advice, found := strings.CutPrefix(r.stderr.String(), "error: 別のMacへ送る範囲にないので使えません: "+outside+"/App.xcodeproj\n次のように打つと、別のMacで走ります。\n")
	if r.code == 0 || f.has("xcodebuild-run") || !found {
		t.Fatalf("exit %d: %s", r.code, r.stderr.String())
	}
	f.expect(f.typed("", advice), 0)
	if !exists(filepath.Join(outside, "DerivedData/Build/Products/Debug/tool")) {
		t.Fatal("did not receive the product")
	}

	// .gitignoreの対象は、指定すれば送る。
	f.write("repro/App.xcodeproj/project.pbxproj", "")
	f.write("DerivedData/probe.xcconfig", "")
	f.set("xcodebuild", "[ -e repro/App.xcodeproj ] && [ -e DerivedData/probe.xcconfig ] && mkdir -p DerivedData/Build/Products/Debug && touch DerivedData/Build/Products/Debug/tool")
	build := " -- xcodebuild -project repro/App.xcodeproj -xcconfig DerivedData/probe.xcconfig -derivedDataPath DerivedData build"
	f.set("xcodebuild-run", "")
	for _, include := range []string{"", " --include repro/App.xcodeproj", " --include DerivedData/probe.xcconfig"} {
		if r := f.typed("", entry+" remote-build"+include+build); r.code == 0 || f.read("xcodebuild-run") != "" || !strings.Contains(r.stderr.String(), "次のように打つと") {
			t.Errorf("%s: exit %d: %s", include, r.code, r.stderr.String())
		}
	}
	f.expect(f.typed("", entry+" remote-build --include repro/App.xcodeproj --include DerivedData/probe.xcconfig"+build), 0)
}

func TestSelectedTestsAreNotSentWhenTheyWouldFailThere(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	f.set("make", `mkdir -p DerivedData/Logs/Test/run.xcresult $products/Scia.app; touch $products/Scia.app/Info.plist`)
	for command, reason := range map[string]string{
		"TEST_RUNNER_OUT=/private/tmp/sheets make test ONLY=A":    "TEST_RUNNER_OUTの/private/tmp/sheets",
		"make test ONLY=A TEST_RUNNER_ARGUMENTS='-o /tmp/sheets'": "TEST_RUNNER_ARGUMENTSの/tmp/sheets",
		// 送る範囲の中でも、.gitignoreの対象は、送らず、受け取らない。
		"TEST_RUNNER_OUT=$PWD/DerivedData/sheets make test ONLY=A": "TEST_RUNNER_OUTの" + f.root + "/DerivedData/sheets",
	} {
		if r := f.typed("", command); r.code == 0 || f.has("make-run") || !strings.Contains(r.stderr.String(), reason) {
			t.Errorf("%s: exit %d: %s", command, r.code, r.stderr.String())
		}
	}
	f.expect(f.typed("", `TEST_RUNNER_A=/usr/share/dict/words TEST_RUNNER_B="$PWD/project.yml $PWD/sheets" TEST_RUNNER_C=/api/v1/accounts TEST_RUNNER_D=1 make test ONLY=A`), 0)
	// この仕組みより前のcommit
	f.write("Makefile", "test:\n\ttrue\n")
	f.set("make-run", "")
	if r := f.typed("", "make test ONLY=A"); r.code == 0 || f.read("make-run") != "" || !strings.Contains(r.stderr.String(), "SIM") {
		t.Errorf("exit %d: %s", r.code, r.stderr.String())
	}
}

func TestEachBuildOfAScriptIsMadeFromTheContentsAtThatTime(t *testing.T) {
	f := newFixture(t)
	f.set("xcodebuild", compile+`
cat project.yml DerivedData/input >> "$FIXTURE/compiled"`)
	f.write("DerivedData/input", "input: 1\n")
	const build = "xcodebuild -scheme S -derivedDataPath DerivedData build-for-testing"
	script := build + "; echo 'name: changed' > project.yml; echo 'input: 2' > DerivedData/input; " + build
	f.expect(f.run("", "remote-build", "--include", "DerivedData/input", "--", "sh", "-c", script), 0)
	if got, want := f.read("compiled"), "name: Scia\ninput: 1\nname: changed\ninput: 2\n"; got != want {
		t.Fatalf("compiled %q, want %q", got, want)
	}
	if f.built() != "name: changed\n" {
		t.Fatalf("app: %q", f.built())
	}
}

// 確かめていない中身を、通ったものとして記録しない。
func TestTestsAreRecordedForTheContentsThatWereCompiled(t *testing.T) {
	f := newFixture(t)
	f.agentShell()
	lend(f, "Scia 1")
	edit := func(contents string) string { return "echo '" + contents + "' > \"$FIXTURE/root/project.yml\"\n" }
	// build-for-testingのときだけ、コンパイルした中身を書いて、続きを走らせる。
	compiling := func(then string) string {
		return compile + "\ncase \"$*\" in *build-for-testing*) cat project.yml > \"$FIXTURE/compiled\"\n" + then + ";; esac"
	}
	// 始めの中身を別のMacでコンパイルする間に、手元の中身が変わる。
	f.set("make", localTest)
	f.set("xcodebuild", compiling(edit("name: edited")))
	f.expect(f.typed("", "make test SIM='Scia 1'"), 0)
	if f.read("compiled") != "name: Scia\n" || f.read("tree-after") != f.read("tree-before") {
		t.Fatalf("compiled %q, tree %q -> %q", f.read("compiled"), f.read("tree-before"), f.read("tree-after"))
	}
	// 入口がmakeを始めたあとに変わっても、頼まれたときの中身を使う。
	f.set("make", edit("name: later")+localTest)
	f.set("xcodebuild", compiling(""))
	f.expect(f.typed("", "make test SIM='Scia 1'"), 0)
	if f.read("compiled") != "name: edited\n" {
		t.Fatalf("compiled %q", f.read("compiled"))
	}

	// このMacでは、今の作業ツリーをコンパイルする。
	f.set("power", "Now drawing from 'Battery Power'")
	f.set("make", localTest)
	f.set("xcodebuild", compiling(edit("name: edited here")))
	f.expect(f.typed("", "make test SIM='Scia 1'"), 0)
	if f.read("tree-after") == f.read("tree-before") {
		t.Fatal("the contents changed while they were compiled here, but the tree did not")
	}
	f.set("make", edit("name: changed")+localTest)
	f.set("xcodebuild-run", "")
	r := f.typed("", "make test SIM='Scia 1'")
	if r.code == 0 || f.read("xcodebuild-run") != "" || !strings.Contains(r.stderr.String(), "作業ツリーが変わった") {
		t.Fatalf("exit %d, xcodebuild: %q, stderr: %s", r.code, f.read("xcodebuild-run"), r.stderr.String())
	}
}
