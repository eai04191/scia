package testdispatch

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"slices"
	"strings"
	"syscall"
	"testing"
	"time"
)

func TestCommandRunsInTheSamePlaceWithTheCurrentContents(t *testing.T) {
	f := newFixture(t)
	f.write("Packages/SciaCore/Sources/a.txt", "changed\n")
	f.write("new file.txt", "untracked\n")
	r := f.run("Packages/SciaCore", "remote", "--", "NAME=a b", "sh", "-c", `echo "$NAME|$PWD"; cat Sources/a.txt "../../new file.txt"; echo problem >&2; exit 7`)
	f.expect(r, 7)
	// 作業コピーの場所は、手元の場所として出る。
	if want := "a b|" + f.root + "/Packages/SciaCore\nchanged\nuntracked\n"; r.stdout.String() != want {
		t.Fatalf("stdout: %q, want %q", r.stdout.String(), want)
	}
	if !strings.HasSuffix(r.stderr.String(), "\nproblem\n") {
		t.Fatalf("stderr: %q", r.stderr.String())
	}
	if f.has("make-run") || len(f.waiting()) != 0 {
		t.Fatal("ran something else or left a ticket")
	}
}

func TestSecondRequestSendsOnlyDifferences(t *testing.T) {
	f := newFixture(t)
	noise := make([]byte, 200_000)
	for i, seed := 0, uint32(1); i < len(noise); i++ {
		seed = seed*1664525 + 1013904223
		noise[i] = byte('a' + seed>>24%26)
	}
	f.write("large.txt", string(noise))
	packs := func() (total int64) {
		found, _ := filepath.Glob(f.remote("quick-1/.git/objects/pack/*.pack"))
		for _, path := range found {
			if info, err := os.Stat(path); err == nil {
				total += info.Size()
			}
		}
		return total
	}
	f.expect(f.run("", "remote", "--", "true"), 0)
	first := packs()
	f.write("project.yml", "name: Scia\nchanged: true\n")
	f.expect(f.run("", "remote", "--", "grep", "changed", "project.yml"), 0)
	if first < 100_000 || packs()-first > 5_000 {
		t.Fatalf("sent %d, then %d bytes", first, packs()-first)
	}
	// 基準にした中身が欠けていたら、全部を受け取り直す。
	found, _ := filepath.Glob(f.remote("quick-1/.git/objects/pack/*"))
	for _, path := range found {
		if err := os.Remove(path); err != nil {
			t.Fatal(err)
		}
	}
	f.write("project.yml", "name: Scia\nchanged: again\n")
	r := f.run("", "remote", "--", "grep", "again", "project.yml")
	f.expect(r, 0)
}

func TestWorkCopyMatchesTheRequestAndKeepsUnchangedFiles(t *testing.T) {
	f := newFixture(t)
	f.expect(f.run("", "remote", "--", "true"), 0)
	when := time.Unix(100, 0)
	kept, copied := f.remote("quick-1/project.yml"), f.remote("quick-1")
	if err := os.Chtimes(kept, when, when); err != nil {
		t.Fatal(err)
	}
	// 前の回が残した、.gitignoreにないファイルと、書き換えたファイルと、消したファイル
	f.set("home/scia/quick-1/leftover", "x")
	f.set("home/scia/quick-1/Packages/SciaCore/Package.swift", "overwritten")
	if err := os.Remove(filepath.Join(copied, "Config/Base.xcconfig")); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(copied, "Packages/SciaCore/.build"), 0755); err != nil {
		t.Fatal(err)
	}
	f.write("Config/Local.xcconfig", "DEVELOPMENT_TEAM = TEAM123\n")
	f.write("Packages/SciaCore/Sources/a.txt", "b\n")
	r := f.run("", "remote", "--", "sh", "-c", `cat Packages/SciaCore/Package.swift Packages/SciaCore/Sources/a.txt Config/Local.xcconfig; ls Config/Base.xcconfig; ls -d Packages/SciaCore/.build; [ ! -e leftover ]`)
	f.expect(r, 0)
	if want := "// fixture\nb\nDEVELOPMENT_TEAM = TEAM123\nConfig/Base.xcconfig\nPackages/SciaCore/.build\n"; r.stdout.String() != want {
		t.Fatalf("stdout: %q", r.stdout.String())
	}
	if info, err := os.Stat(kept); err != nil || !info.ModTime().Equal(when) {
		t.Fatalf("rewrote an unchanged file: %v %v", info, err)
	}
}

func TestChangedFilesComeBack(t *testing.T) {
	f := newFixture(t)
	f.write("gone.txt", "gone\n")
	change := `echo edited >> project.yml; printf 'a\0b' > "new file.bin"; rm gone.txt; mkdir -p DerivedData; echo ignored > DerivedData/out`
	r := f.run("Packages", "remote", "--", "sh", "-c", "cd ..; "+change)
	f.expect(r, 0)
	if status := f.git("status", "--porcelain"); status != "M project.yml\n?? \"new file.bin\"" || exists(filepath.Join(f.root, "gone.txt")) {
		t.Fatalf("status: %q", status)
	}
	if data, _ := os.ReadFile(filepath.Join(f.root, "new file.bin")); string(data) != "a\x00b" {
		t.Fatalf("binary file: %q", data)
	}
	// 失敗した回の分は受け取らない。
	f.expect(f.run("", "remote", "--", "sh", "-c", "echo failed > project.yml; exit 1"), 1)
	if data, _ := os.ReadFile(filepath.Join(f.root, "project.yml")); string(data) != "name: Scia\nedited\n" {
		t.Fatalf("project.yml: %q", data)
	}
}

func TestChangesAreNotAppliedOverNewerEdits(t *testing.T) {
	f := newFixture(t)
	r := f.start("", "remote", "--", "sh", "-c", `: > "$FIXTURE/started"; while [ ! -e "$FIXTURE/go" ]; do sleep 0.01; done; echo remote > project.yml; echo remote > another.txt`)
	f.until("the command", func() bool { return f.has("started") })
	f.write("project.yml", "name: edited here\n")
	f.set("go", "")
	f.expect(f.wait(r), 1)
	if data, _ := os.ReadFile(filepath.Join(f.root, "project.yml")); string(data) != "name: edited here\n" || exists(filepath.Join(f.root, "another.txt")) {
		t.Fatalf("applied over a newer edit: %q", data)
	}
	_, path, found := strings.Cut(r.stderr.String(), "差分は")
	path, _, _ = strings.Cut(path, "にあります")
	if data, err := os.ReadFile(path); !found || err != nil || !strings.Contains(string(data), "another.txt") {
		t.Fatalf("patch: %v %s", err, r.stderr.String())
	}
}

func TestRequestFromOutsideGitSendsTheGivenRoot(t *testing.T) {
	f := newFixture(t)
	outside := filepath.Join(f.dir, "outside")
	put := func(name, contents string) {
		t.Helper()
		path := filepath.Join(outside, name)
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(contents), 0644); err != nil {
			t.Fatal(err)
		}
	}
	put("package/Package.swift", "// other\n")
	put("package/.build/here", "")
	put("sibling/file", "sibling\n")
	inside := "../outside/package"
	if r := f.run(inside, "remote", "--", "true"); r.code == 0 || !strings.Contains(r.stderr.String(), "--root") {
		t.Fatalf("exit %d: %s", r.code, r.stderr.String())
	}
	command := "cat Package.swift ../sibling/file; ls -A; echo made > made.txt; mkdir -p .build; echo built > .build/there"
	r := f.run(inside, "remote", "--root", "..", "--", "sh", "-c", command)
	f.expect(r, 0)
	if want := "// other\nsibling\nPackage.swift\n"; r.stdout.String() != want {
		t.Fatalf("stdout: %q", r.stdout.String())
	}
	if data, err := os.ReadFile(filepath.Join(outside, "package/made.txt")); err != nil || string(data) != "made\n" {
		t.Fatalf("made.txt: %q %v", data, err)
	}
	// 差分ビルドに使えるよう、ビルドの結果は、次の依頼まで残る。
	put("package/Package.swift", "// changed\n")
	r = f.run(inside, "remote", "--root", "..", "--", "cat", "Package.swift", ".build/there")
	f.expect(r, 0)
	if want := "// changed\nbuilt\n"; r.stdout.String() != want {
		t.Fatalf("stdout: %q", r.stdout.String())
	}
	// Sciaの作業コピーには触らない。
	if exists(f.remote("quick-1/.git")) || exists(f.remote("quick-2/.git")) {
		t.Fatal("used a work copy of Scia")
	}
	// 入れ子のリポジトリは、中身を送れないまま走らせない。
	put("clone/file", "x")
	for _, args := range [][]string{{"init", "-q"}, {"add", "."}, {"-c", "user.name=x", "-c", "user.email=x@example.invalid", "commit", "-qm", "x"}} {
		if data, err := exec.Command("git", append([]string{"-C", filepath.Join(outside, "clone")}, args...)...).CombinedOutput(); err != nil {
			t.Fatalf("git %v: %v: %s", args, err, data)
		}
	}
	if r := f.run(inside, "remote", "--root", "..", "--", "true"); r.code == 0 || !strings.Contains(r.stderr.String(), "入れ子のgitのリポジトリの中身は送れません") {
		t.Fatalf("exit %d: %s", r.code, r.stderr.String())
	}
}

func TestRootThatCannotBeSentIsRefusedBeforeItIsWritten(t *testing.T) {
	f := newFixture(t)
	f.write("DerivedData/large/file", "")
	if err := os.Truncate(filepath.Join(f.root, "DerivedData/large/file"), packLimit+1); err != nil {
		t.Fatal(err)
	}
	f.write("DerivedData/package/Package.swift", "")
	for _, tc := range []struct{ dir, root, want string }{
		{"DerivedData/large", ".", "500MBを超えています"},
		{"DerivedData/large", "/", "送る範囲が広すぎます"},
		{"DerivedData/package", "", "--root <フォルダー>を渡してください"},
	} {
		args := []string{"remote", "--", "true"}
		if tc.root != "" {
			args = []string{"remote", "--root", tc.root, "--", "true"}
		}
		if r := f.run(tc.dir, args...); r.code == 0 || !strings.Contains(r.stderr.String(), tc.want) {
			t.Errorf("%+v: exit %d: %s", tc, r.code, r.stderr.String())
		}
	}
	f.expect(f.run("DerivedData/package", "remote", "--root", ".", "--", "cat", "Package.swift"), 0)
}

func TestChangesUnderAFolderOfAnotherRepositoryComeBack(t *testing.T) {
	f := newFixture(t)
	r := f.run("Packages/SciaCore", "remote", "--root", ".", "--", "sh", "-c", "echo remote > Sources/a.txt; echo made > made.txt")
	f.expect(r, 0)
	if status := f.git("status", "--porcelain"); status != "M Packages/SciaCore/Sources/a.txt\n?? Packages/SciaCore/made.txt" {
		t.Fatalf("status: %q\n%s", status, r.stderr.String())
	}
}

func TestBuiltProgramIsReceivedFromTheFolderOfThePackage(t *testing.T) {
	f := newFixture(t)
	f.set("swift", "mkdir -p .build/out/Release; echo built > .build/out/Release/tool; ln -sfn out/Release .build/release")
	build := []string{"--", "swift", "build", "--package-path", "Packages/SciaCore", "-c", "release"}
	for output, file := range map[string]string{".build/release/tool": ".build/release/tool", ".build/release": ".build/release/tool"} {
		// 手元に前のビルドが残っている。
		f.write("Packages/SciaCore/.build/out/Release/tool", "earlier\n")
		_ = os.RemoveAll(filepath.Join(f.root, "Packages/SciaCore/.build/release"))
		if err := os.Symlink("out/Release", filepath.Join(f.root, "Packages/SciaCore/.build/release")); err != nil {
			t.Fatal(err)
		}
		r := f.run("", append([]string{"remote", "--output", "Packages/SciaCore/" + output}, build...)...)
		f.expect(r, 0)
		if data, err := os.ReadFile(filepath.Join(f.root, "Packages/SciaCore", file)); err != nil || string(data) != "built\n" {
			t.Errorf("%s: %q %v", output, data, err)
		}
		if strings.Contains(r.stderr.String(), "手元に届きません") {
			t.Errorf("%s: %s", output, r.stderr.String())
		}
	}
	r := f.run("", append([]string{"remote"}, build...)...)
	f.expect(r, 0)
	if want := "--output Packages/SciaCore/.build/release/<名前>"; !strings.Contains(r.stderr.String(), want) {
		t.Errorf("stderr: %s", r.stderr.String())
	}
}

func TestIgnoredFilesAreSentAndReturnedOnRequest(t *testing.T) {
	f := newFixture(t)
	f.write("Packages/SciaCore/.build/input file", "input\n")
	f.write("DerivedData/result/old", "old")
	r := f.run("Packages/SciaCore", "remote", "--include", ".build/input file", "--output", "../../DerivedData/result", "--",
		"sh", "-c", `mkdir -p ../../DerivedData/result; ln -s target ../../DerivedData/result/link; cp ".build/input file" ../../DerivedData/result/new`)
	f.expect(r, 0)
	entries, err := os.ReadDir(filepath.Join(f.root, "DerivedData/result"))
	if err != nil || len(entries) != 2 {
		t.Fatalf("result: %v %v", entries, err)
	}
	if data, err := os.ReadFile(filepath.Join(f.root, "DerivedData/result/new")); err != nil || string(data) != "input\n" {
		t.Fatalf("new: %q %v", data, err)
	}
	if f.git("status", "--porcelain") != "" {
		t.Fatalf("status: %s", f.git("status", "--porcelain"))
	}
	// 送ったものは、次の依頼に残さない。前の依頼が作ったものは、この依頼の結果として返さない。
	if exists(f.remote("quick-1/Packages/SciaCore/.build/input file")) {
		t.Fatal("left an included file")
	}
	r = f.run("", "remote", "--output", "DerivedData/result", "--", "true")
	f.expect(r, 1)
	if data, err := os.ReadFile(filepath.Join(f.root, "DerivedData/result/new")); err != nil || string(data) != "input\n" {
		t.Fatalf("replaced a result with nothing: %q %v", data, err)
	}
	// 落ちた回でも、作られたものは受け取る。
	f.expect(f.run("", "remote", "--output", "DerivedData/result", "--", "sh", "-c", "mkdir -p DerivedData; echo failed > DerivedData/result; exit 4"), 4)
	if data, err := os.ReadFile(filepath.Join(f.root, "DerivedData/result")); err != nil || string(data) != "failed\n" {
		t.Fatalf("result of a failed run: %q %v", data, err)
	}
	for _, args := range [][]string{{"--include", "project.yml"}, {"--output", "project.yml"}, {"--include", "DerivedData/missing"}, {"--output", "../elsewhere"}, {"--output", "."}} {
		if r := f.run("", append(append([]string{"remote"}, args...), "--", "true")...); r.code == 0 {
			t.Errorf("accepted %v", args)
		}
	}
}

// 末尾に/のある.gitignoreの決まりは、まだないフォルダーでは、末尾に/を付けないと一致しない。
func TestFolderThatDoesNotExistYetIsReceived(t *testing.T) {
	f := newFixture(t)
	for _, output := range []string{".build", f.root + "/Packages/SciaCore/.build/"} {
		for range 2 {
			f.expect(f.run("Packages/SciaCore", "remote", "--output", output, "--", "sh", "-c", "mkdir .build; echo $$ > .build/made"), 0)
		}
		made := filepath.Join(f.root, "Packages/SciaCore/.build")
		if !exists(made + "/made") {
			t.Errorf("did not receive %s", output)
		}
		if err := os.RemoveAll(made); err != nil {
			t.Fatal(err)
		}
	}
	// 指す先のないシンボリックリンクの先は、gitに調べさせられない。
	f.write("Packages/SciaCore/.build/kept", "")
	if err := os.Symlink("missing", filepath.Join(f.root, "Packages/SciaCore/.build/latest")); err != nil {
		t.Fatal(err)
	}
	f.expect(f.run("Packages/SciaCore", "remote", "--output", ".build/latest", "--", "sh", "-c", "mkdir -p .build; echo made > .build/latest"), 0)
	if got := f.read("root/Packages/SciaCore/.build/latest"); got != "made\n" {
		t.Fatalf("latest: %q", got)
	}
}

// 受け取るものを入れ替えると、受け取ったばかりのものや、ほかの回の記録まで消える指定と、送ったものが走らせる前に消える指定
func TestOverlappingFilesAreRefusedBeforeRunning(t *testing.T) {
	f := newFixture(t)
	f.write("DerivedData/test-logs/earlier.log", "earlier\n")
	outside := filepath.Join(f.dir, "outside")
	if err := os.MkdirAll(filepath.Join(outside, ".build/debug"), 0755); err != nil {
		t.Fatal(err)
	}
	f.write("DerivedData/sent/part", "part\n")
	for _, args := range [][]string{
		{"--include", "DerivedData/sent", "--include", "DerivedData/sent/part"},
		{"--include", "DerivedData/sent/part", "--include", "DerivedData/Sent"},
		{"--include", "DerivedData/sent", "--output", "DerivedData/sent"},
		{"--include", "DerivedData/sent/part", "--output", "DerivedData/sent"},
		{"--output", "DerivedData"},
		{"--output", f.root + "/DerivedData/"},
		{"--output", "deriveddata"},
		{"--output", "DerivedData/result", "--output", "DerivedData/result/part"},
		{"--output", "DerivedData/result/part", "--output", "DerivedData/Result"},
		{"--root", outside, "--output", outside + "/.build/debug", "--output", outside + "/.build"},
	} {
		dir := ""
		if args[0] == "--root" {
			dir = "../outside"
		}
		r := f.run(dir, append(append([]string{"remote"}, args...), "--", "sh", "-c", "mkdir -p DerivedData/result/part .build/debug; echo ran")...)
		if r.code == 0 || r.stdout.Len() > 0 {
			t.Errorf("%v: exit %d, stdout: %s, stderr: %s", args, r.code, r.stdout.String(), r.stderr.String())
		}
	}
	if !exists(filepath.Join(f.root, "DerivedData/test-logs/earlier.log")) || !exists(filepath.Join(outside, ".build/debug")) {
		t.Fatal("deleted files on this Mac")
	}
	// 送ったフォルダーの中のものを、作り直して受け取る。
	f.expect(f.run("", "remote", "--include", "DerivedData/sent", "--output", "DerivedData/sent/part", "--", "sh", "-c", "[ ! -e DerivedData/sent/part ] && echo made > DerivedData/sent/part"), 0)
	if got := f.read("root/DerivedData/sent/part"); got != "made\n" {
		t.Fatalf("part: %q", got)
	}
	// 同じものを2回渡しても、1回と同じに扱う。make menu-editorのページは、--outputがなくても受け取る。
	f.set("make", "mkdir -p DerivedData; echo page > DerivedData/menu-editor.html")
	f.expect(f.run("", "remote", "--output", "DerivedData/Menu-editor.html", "--", "make", "menu-editor"), 0)
	if !exists(filepath.Join(f.root, "DerivedData/menu-editor.html")) {
		t.Fatal("did not receive the page")
	}
}

func TestEnvironmentReadByTheCodeIsPassed(t *testing.T) {
	f := newFixture(t)
	f.write("Packages/SciaCore/Sources/a.swift", `let seed = ProcessInfo.processInfo.environment["SCIA_SEED"]; let home = environment["HOME"]; let c = getenv("C_VALUE")`)
	f.env = append(f.env, "SCIA_SEED=3 7", "C_VALUE=c", "TEST_RUNNER_SHEETS=1", "SCIA_UNKNOWN_TOKEN=secret")
	r := f.run("", "remote", "--", "C_VALUE=given", "sh", "-c", `echo "$SCIA_SEED|$C_VALUE|$TEST_RUNNER_SHEETS|$SCIA_UNKNOWN_TOKEN|$HOME"`)
	f.expect(r, 0)
	if want := "3 7|given|1||" + filepath.Join(f.dir, "home") + "\n"; r.stdout.String() != want {
		t.Fatalf("stdout: %q, want %q", r.stdout.String(), want)
	}
}

func TestBuildsOfEarlierRequestsAreNotReused(t *testing.T) {
	f := newFixture(t)
	bundle := "Packages/SciaCore/.build/out/Products/Debug/SciaCoreTests.xctest"
	run := `[ -e ` + bundle + ` ] && echo "stale result"`
	f.expect(f.run("", "remote", "--", "sh", "-c", "mkdir -p "+bundle), 0)
	if r := f.run("", "remote", "--", "sh", "-c", run+"; : test-without-building; exit 1"); r.code != 1 || strings.Contains(r.stdout.String(), "stale") || !strings.Contains(r.stderr.String(), "1つの依頼") {
		t.Fatalf("exit %d, stdout: %s, stderr: %s", r.code, r.stdout.String(), r.stderr.String())
	}
	f.expect(f.run("", "remote", "--", "swift", "test", "--skip-build", "--filter", "A"), 0)
	if f.read("swift-run") != "test --filter A\n" {
		t.Fatalf("swift: %q", f.read("swift-run"))
	}
}

// 前の入口が、先頭の依頼を決めるのに使っていた手順。mainを取り込んでいないbranchは、これを使い続ける。
func previousFirstTicket(t *testing.T, waiting string) string {
	t.Helper()
	entries, err := os.ReadDir(waiting)
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range entries {
		name := e.Name()
		if strings.HasPrefix(name, ".") {
			continue
		}
		pid := name[strings.LastIndex(name, "-")+1:]
		path := filepath.Join(waiting, name)
		out, err := exec.Command("ps", "-p", pid, "-o", "command=").Output()
		if err == nil && strings.Contains(string(out), "test-dispatch") {
			return path
		}
		if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
			t.Fatal(err)
		}
	}
	return ""
}

func TestPriorityAcrossClassesAndPreviousEntries(t *testing.T) {
	f := newFixture(t)
	free := f.occupy("quick-1", "quick-2", "slot-1", "slot-2")
	waiting := filepath.Join(f.root, ".git/scia-test-slots/waiting")
	next := func(count int) {
		t.Helper()
		f.until(fmt.Sprintf("%d tickets", count), func() bool { return len(f.waiting()) == count })
	}
	long := f.start("", "dispatch", "check", "", "")
	next(1)
	// 前の入口が置いたチケット。名前の形は長いものと同じ。
	previous := exec.Command("/bin/sh", "-c", "sleep 60; : test-dispatch")
	if err := previous.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() { _ = previous.Process.Kill(); _ = previous.Wait() }()
	old := filepath.Join(waiting, fmt.Sprintf("%010d-%d", 2, previous.Process.Pid))
	if err := os.WriteFile(old, nil, 0644); err != nil {
		t.Fatal(err)
	}
	later := f.start("", "dispatch", "check", "", "")
	next(3)
	short := f.start("", "remote", "--", "true")
	next(4)
	front := f.start("", "dispatch", "check-test", "", "", "front")
	next(5)

	// 前の入口から見ても、新しいチケットは消されず、mainへの取り込み、短いもの、長いものの順に並ぶ。
	if first := previousFirstTicket(t, waiting); !strings.HasSuffix(first, fmt.Sprintf("-%d", front.cmd.Process.Pid)) {
		t.Fatalf("first ticket: %s", first)
	}
	if second := f.waiting()[1]; !strings.HasSuffix(second, fmt.Sprintf("-%d", short.cmd.Process.Pid)) {
		t.Fatalf("order: %v", f.waiting())
	}
	free()
	f.expect(f.wait(front), 0)
	f.expect(f.wait(short), 0)
	f.expect(f.wait(long), 0)
	// 前の入口の番が来て、それが済むまで、あとから並んだ依頼は枠が空いていても待つ。
	if first := previousFirstTicket(t, waiting); first != old {
		t.Fatalf("the previous entry never gets its turn: %s", first)
	}
	select {
	case <-later.done:
		t.Fatal("overtook the previous entry")
	case <-time.After(500 * time.Millisecond):
	}
	if err := os.Remove(old); err != nil {
		t.Fatal(err)
	}
	f.expect(f.wait(later), 0)
}

func TestStoppedRequestDoesNotHoldUpOthers(t *testing.T) {
	f := newFixture(t)
	free := f.occupy("slot-1", "slot-2")
	stopped := f.start("", "dispatch", "check", "", "")
	f.until("the first ticket", func() bool { return len(f.waiting()) == 1 })
	if err := syscall.Kill(stopped.cmd.Process.Pid, syscall.SIGSTOP); err != nil {
		t.Fatal(err)
	}
	next := f.start("", "dispatch", "check", "", "")
	f.until("the second ticket", func() bool { return len(f.waiting()) == 2 })
	free()
	f.expect(f.wait(next), 0)
	if len(f.waiting()) != 1 {
		t.Fatalf("tickets: %v", f.waiting())
	}
	if err := syscall.Kill(stopped.cmd.Process.Pid, syscall.SIGCONT); err != nil {
		t.Fatal(err)
	}
	f.expect(f.wait(stopped), 0)
}

func (f fixture) waiting() []string {
	var names []string
	entries, _ := os.ReadDir(filepath.Join(f.root, ".git/scia-test-slots/waiting"))
	for _, e := range entries {
		if !strings.HasPrefix(e.Name(), ".") {
			names = append(names, e.Name())
		}
	}
	return names
}

func TestSlotsPerKindOfRequest(t *testing.T) {
	front, first, second, device, long := ticket{path: "f"}, ticket{path: "1", quick: true}, ticket{path: "2", quick: true}, ticket{path: "d"}, ticket{path: "l"}
	quick, both := []string{remotejob.SlotQuick}, []string{remotejob.SlotQuick, remotejob.SlotDevice}
	for _, tc := range []struct {
		name  string
		line  []ticket
		wants [][]string
	}{
		{"alone", []ticket{long}, [][]string{{remotejob.SlotDevice}}},
		{"short before long", []ticket{first, second, long}, [][]string{both, nil, nil}},
		{"keeps devices for a merge", []ticket{front, first, second}, [][]string{{remotejob.SlotDevice}, quick, nil}},
		{"device test before others", []ticket{device, first, long}, [][]string{{remotejob.SlotDevice}, quick, nil}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			for i, want := range tc.wants {
				if got := tc.line[i].slots(tc.line); !slices.Equal(got, want) {
					t.Errorf("%s: %v, want %v", tc.line[i].path, got, want)
				}
			}
		})
	}
}

func TestShortRequestTakesTheSlotThatBecomesFree(t *testing.T) {
	f := newFixture(t)
	freeQuick, freeDevice := f.occupy("quick-1", "quick-2"), f.occupy("slot-1", "slot-2")
	defer freeQuick()
	r := f.start("", "remote", "--", "true")
	f.until("a connection", func() bool { return exists(f.remote("jobs")) })
	freeDevice()
	f.expect(f.wait(r), 0)
	if !strings.Contains(r.stderr.String(), "（slot-") {
		t.Fatalf("stderr: %s", r.stderr.String())
	}
	// 端末の付いた枠でも、端末には触らない。
	if f.has("xcrun-run") || exists(f.remote("idle-watch-1.pid")) {
		t.Fatal("touched a simulator")
	}
}

func TestLongRequestRunsOnASimulatorAndRecordsTheStamp(t *testing.T) {
	f := newFixture(t)
	f.set("make", `case "$1" in *-here) mkdir -p DerivedData/checked/Scia.app; echo app > DerivedData/checked/Scia.app/Info.plist;; esac`)
	f.expect(f.run("", "dispatch", "check", "", ""), 0)
	tree := f.git("rev-parse", "HEAD^{tree}")
	if !exists(filepath.Join(f.root, ".git/scia-check/check", tree)) || exists(filepath.Join(f.root, ".git/scia-check/test", tree)) {
		t.Fatal("recorded the wrong stamp")
	}
	if !exists(filepath.Join(f.root, "DerivedData/checked/Scia.app/Info.plist")) {
		t.Fatal("did not receive the app")
	}
	if want := f.root + " --no-print-directory check-settings-compat\n" + f.remote("tree-1") + " check-here SIM=Scia Remote 1 ONLY=\n"; f.read("make-run") != want {
		t.Fatalf("make: %q, want %q", f.read("make-run"), want)
	}
	if !strings.Contains(f.read("xcrun-run"), "bootstatus Scia Remote 1 -b") {
		t.Fatalf("simulator: %q", f.read("xcrun-run"))
	}
	if err := exec.Command("pgrep", "-f", f.remote("idle-watch-1 idle 1 Scia Remote 1")).Run(); err != nil {
		t.Fatal("no idle watcher")
	}
}

func TestOtherRequestsNeverRecordStamps(t *testing.T) {
	f := newFixture(t)
	f.set("make", `echo '✔ Test run with 1 test in 1 suite passed after 0.001 seconds.'`)
	for _, args := range [][]string{{"remote", "test-core"}, {"remote", "--", "make", "check"}, {"remote", "--", "true"}} {
		f.expect(f.run("", args...), 0)
	}
	if exists(filepath.Join(f.root, ".git/scia-check")) {
		t.Fatal("recorded a stamp")
	}
}

func TestFailedLongRequestReturnsItsRecords(t *testing.T) {
	f := newFixture(t)
	f.set("make", `[ "$1" = test-here ] || return 0
mkdir -p DerivedData/test-logs/failed-now; echo result > DerivedData/test-logs/failed-now/result
echo "Tests.swift:1:1: error: broken"; exit 2`)
	r := f.run("", "dispatch", "test", "", "")
	f.expect(r, 2)
	if !strings.Contains(r.stdout.String(), "Tests.swift:1:1: error: broken") {
		t.Fatalf("stdout: %s", r.stdout.String())
	}
	logs, _ := filepath.Glob(filepath.Join(f.root, "DerivedData/test-logs/remote-output-*/make.log"))
	if data, err := os.ReadFile(filepath.Join(f.root, "DerivedData/test-logs/failed-now/result")); err != nil || string(data) != "result\n" || len(logs) != 1 {
		t.Fatalf("records: %q %v %v", data, err, logs)
	}
	if exists(filepath.Join(f.root, ".git/scia-check")) {
		t.Fatal("recorded a stamp for a failed run")
	}
}

func TestRemoteCheckNeitherWaitsNorRunsHere(t *testing.T) {
	for _, tc := range []struct {
		name  string
		setup func(f fixture)
		want  int
	}{
		{"no free slot", func(f fixture) { f.t.Cleanup(f.occupy("slot-1", "slot-2")) }, 75},
		{"on battery", func(f fixture) { f.set("power", "Now drawing from 'Battery Power'") }, 75},
		{"unreachable", func(f fixture) { f.set("offline", "") }, 69},
		{"not configured", func(f fixture) { _ = os.Remove(filepath.Join(f.root, ".git/scia-remote-test.conf")) }, 75},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newFixture(t)
			tc.setup(f)
			f.expect(f.run("", "remote", "check"), tc.want)
			if f.has("make-run") {
				t.Fatalf("ran make: %s", f.read("make-run"))
			}
		})
	}
}

func TestRunsHereOnlyWhenTheOtherMacCannotTakeRequests(t *testing.T) {
	for _, tc := range []struct {
		name  string
		setup func(f fixture)
	}{
		{"unreachable for a while", func(f fixture) { f.unreachable() }},
		{"on battery", func(f fixture) { f.set("power", "Now drawing from 'Battery Power'") }},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f := newFixture(t)
			tc.setup(f)
			// このMacの枠も、2つとも使われている間は待つ。
			var locks []*os.File
			for _, name := range []string{"local-1.lock", "local-2.lock"} {
				f.write(filepath.Join(".git/scia-test-slots", name), "")
				lock, err := tool.Lock(t.Context(), filepath.Join(f.root, ".git/scia-test-slots", name), 0)
				if err != nil {
					t.Fatal(err)
				}
				defer lock.Close()
				locks = append(locks, lock)
			}
			r := f.start("Packages", "remote", "--", "sh", "-c", `pwd > "$FIXTURE/place"; exit 3`)
			select {
			case <-r.done:
				t.Fatalf("did not wait for a slot of this Mac: %s", r.stderr.String())
			case <-time.After(time.Second):
			}
			locks[1].Close()
			f.expect(f.wait(r), 3)
			if f.read("place") != f.root+"/Packages\n" || !strings.Contains(r.stderr.String(), "このMacで走らせます") {
				t.Fatalf("place: %q, stderr: %s", f.read("place"), r.stderr.String())
			}
		})
	}
	t.Run("busy", func(t *testing.T) {
		f := newFixture(t)
		defer f.occupy("quick-1", "quick-2", "slot-1", "slot-2")()
		r := f.start("", "remote", "--", "sh", "-c", `: > "$FIXTURE/ran"`)
		select {
		case <-r.done:
			t.Fatalf("did not wait: %s", r.stderr.String())
		case <-time.After(2 * time.Second):
		}
		if f.has("ran") {
			t.Fatal("ran here")
		}
	})
}

// unreachable は、別のMacに、しばらく届いていない状態にする。
func (f fixture) unreachable() {
	f.t.Helper()
	f.set("offline", "")
	f.outage(time.Hour, 20*time.Second)
}

// outage は、別のMacにつながらなかった記録を置く。
func (f fixture) outage(since, last time.Duration) {
	f.t.Helper()
	data, err := json.Marshal(outage{Since: time.Now().Add(-since), Last: time.Now().Add(-last)})
	if err != nil {
		f.t.Fatal(err)
	}
	f.write(".git/scia-test-slots/remote-outage.json", string(data))
}

func TestKilledRequestStopsTheRunOnThisMacBeforeFreeingItsSlot(t *testing.T) {
	f := newFixture(t)
	f.unreachable()
	r := f.start("", "remote", "--", "sh", "-c", `trap 'sleep 0.2; : > "$FIXTURE/cleaned"; exit 0' TERM; : > "$FIXTURE/started"; while :; do sleep 0.05; done`)
	f.until("the command", func() bool { return f.has("started") })
	if err := r.cmd.Process.Kill(); err != nil {
		t.Fatal(err)
	}
	f.until("the slot", func() bool { return !f.locked("local-1") })
	if !f.has("cleaned") {
		t.Fatal("freed the slot before the command stopped")
	}
}

func TestSingleOldFailureDoesNotCountAsAnOutage(t *testing.T) {
	f := newFixture(t)
	f.outage(8*time.Hour, 8*time.Hour)
	f.set("offline", "")
	r := f.start("", "remote", "--", "true")
	f.until("the failure", func() bool {
		o := reachability{filepath.Join(f.root, ".git/scia-test-slots/remote-outage.json")}.outage()
		return time.Since(o.Since) < time.Minute
	})
	if err := os.Remove(filepath.Join(f.dir, "offline")); err != nil {
		t.Fatal(err)
	}
	f.expect(f.wait(r), 0)
	if strings.Contains(r.stderr.String(), "このMacで") {
		t.Fatalf("stderr: %s", r.stderr.String())
	}
}

func TestRequestThatReachedTheOtherMacWaitsForItAgain(t *testing.T) {
	d := &dispatcher{reachability: reachability{filepath.Join(t.TempDir(), "outage")}, stderr: io.Discard}
	p := plan{}
	if err := d.postpone(&p, result{outcome: refused, reason: "refused"}); err != nil || !p.here {
		t.Fatalf("%+v %v", p, err)
	}
	if err := d.postpone(&p, result{outcome: unreachable, accepted: true}); err != nil || p.here || p.reason != "" {
		t.Fatalf("%+v %v", p, err)
	}
}

func TestShortOutageIsWaitedOut(t *testing.T) {
	now := time.Now()
	for _, tc := range []struct {
		name  string
		since time.Time
		want  bool
	}{
		{"never failed", time.Time{}, false},
		{"just failed", now.Add(-30 * time.Second), false},
		{"still failing after a minute", now.Add(-time.Minute), true},
	} {
		if got := (outage{Since: tc.since, Last: now}).gaveUp(now); got != tc.want {
			t.Errorf("%s: %v", tc.name, got)
		}
	}
	f := newFixture(t)
	f.set("offline", "")
	record := filepath.Join(f.root, ".git/scia-test-slots/remote-outage.json")
	r := f.start("", "remote", "--", "true")
	f.until("the first failure", func() bool { return exists(record) })
	if err := os.Remove(filepath.Join(f.dir, "offline")); err != nil {
		t.Fatal(err)
	}
	f.expect(f.wait(r), 0)
	if exists(record) || !strings.Contains(r.stderr.String(), "（quick-") {
		t.Fatalf("stderr: %s", r.stderr.String())
	}
}

func TestRunIsRepeatedWhenTheOtherMacLosesTheRequest(t *testing.T) {
	f := newFixture(t)
	r := f.start("", "remote", "--", "sh", "-c", `echo run >> "$FIXTURE/runs"
[ "$(wc -l < "$FIXTURE/runs")" -gt 1 ] || while :; do sleep 0.05; done`)
	f.until("the command", func() bool { return f.read("runs") != "" })
	f.set("lost", "")
	f.expect(f.wait(r), 0)
	if len(strings.Fields(f.read("runs"))) != 2 {
		t.Fatalf("runs: %q\n%s", f.read("runs"), r.stderr.String())
	}
}

// 前の中身が残っていない作業コピーには、全部を送る。
func TestRequestIsSentAgainWhenTheConnectionBreaksWhileSending(t *testing.T) {
	f := newFixture(t)
	noise := make([]byte, 4<<20)
	if _, err := rand.Read(noise); err != nil {
		t.Fatal(err)
	}
	f.write("large", string(noise))
	f.set("cut", "1000000")
	r := f.run("", "remote", "--", "sh", "-c", `echo run >> "$FIXTURE/runs"`)
	f.expect(r, 0)
	if f.has("cut") || f.read("runs") != "run\n" || !strings.Contains(r.stderr.String(), "接続が切れました") {
		t.Fatalf("runs: %q, stderr: %s", f.read("runs"), r.stderr.String())
	}
}

func TestRequestThatIsLostAgainAndAgainRunsHere(t *testing.T) {
	f := newFixture(t)
	r := f.start("", "remote", "--", "sh", "-c", `case "$PWD" in "$FIXTURE/root") echo here >> "$FIXTURE/runs"; exit 3 ;; esac
echo there >> "$FIXTURE/runs"; : > "$FIXTURE/lost"; while :; do sleep 0.05; done`)
	f.until("the end of the runs on the other Mac", func() bool {
		select {
		case <-r.done:
			return true
		default:
			return strings.Count(f.read("runs"), "there") > maximumLosses
		}
	})
	if got, want := f.read("runs"), strings.Repeat("there\n", maximumLosses)+"here\n"; got != want {
		t.Fatalf("runs: %q, want %q\n%s", got, want, r.stderr.String())
	}
	if f.expect(r, 3); !strings.Contains(r.stderr.String(), "接続が3回切れたので、このMacで走らせます") {
		t.Fatalf("stderr: %s", r.stderr.String())
	}
}

func TestLostRunIsStoppedBeforeItRunsAgain(t *testing.T) {
	f := newFixture(t)
	r := f.start("", "remote", "--", "sh", "-c", `echo $$ >> "$FIXTURE/pids"
[ "$(wc -l < "$FIXTURE/pids")" -gt 1 ] || while :; do sleep 0.05; done
! kill -0 "$(head -1 "$FIXTURE/pids")" 2>/dev/null`)
	f.until("the command", func() bool { return f.read("pids") != "" })
	f.set("offline", "")
	f.until("the outage", func() bool { return exists(filepath.Join(f.root, ".git/scia-test-slots/remote-outage.json")) })
	if err := os.Remove(filepath.Join(f.dir, "offline")); err != nil {
		t.Fatal(err)
	}
	f.expect(f.wait(r), 0)
	if len(strings.Fields(f.read("pids"))) != 2 {
		t.Fatalf("runs: %q", f.read("pids"))
	}
}

func TestInterruptedRequestStopsTheCommandAndFreesTheSlot(t *testing.T) {
	for name, signal := range map[string]syscall.Signal{"terminated": syscall.SIGTERM, "killed": syscall.SIGKILL} {
		t.Run(name, func(t *testing.T) {
			f := newFixture(t)
			r := f.start("", "remote", "--", "sh", "-c", `trap 'sleep 0.2; : > "$FIXTURE/cleaned"; exit 0' TERM; echo $$ > "$FIXTURE/pid"; while :; do sleep 0.05; done`)
			f.until("the command", func() bool { return f.read("pid") != "" })
			if err := r.cmd.Process.Signal(signal); err != nil {
				t.Fatal(err)
			}
			f.expect(f.wait(r), 128+int(signal))
			if signal == syscall.SIGTERM && !f.has("cleaned") {
				t.Fatal("returned before the command cleaned up")
			}
			f.until("the slot", func() bool {
				lock, err := tool.Lock(t.Context(), f.remote("quick-1.lock"), 0)
				if err != nil {
					return false
				}
				lock.Close()
				return true
			})
			if !f.has("cleaned") {
				t.Fatal("freed the slot before the command stopped")
			}
		})
	}
}

func TestBrokenWorkCopyMovesToAnotherSlotAndIsRebuilt(t *testing.T) {
	f := newFixture(t)
	f.expect(f.run("", "remote", "--", "true"), 0)
	// 途中で電源が切れたときのように、.gitが壊れている
	if err := os.WriteFile(f.remote("quick-1/.git/HEAD"), nil, 0644); err != nil {
		t.Fatal(err)
	}
	r := f.run("", "remote", "--", "cat", "project.yml")
	f.expect(r, 0)
	if r.stdout.String() != "name: Scia\n" || !strings.Contains(r.stderr.String(), "quick-1を使えません") {
		t.Fatalf("stdout: %q, stderr: %s", r.stdout.String(), r.stderr.String())
	}
	defer f.occupy("quick-2")()
	r = f.run("", "remote", "--", "cat", "project.yml")
	f.expect(r, 0)
	if r.stdout.String() != "name: Scia\n" || !strings.Contains(r.stderr.String(), "（quick-1）") {
		t.Fatalf("stdout: %q, stderr: %s", r.stdout.String(), r.stderr.String())
	}
}

func TestUnusableOtherMacIsNotReportedAsAFailedTest(t *testing.T) {
	f := newFixture(t)
	f.set("security", "exit 1")
	r := f.run("", "remote", "--", "true")
	f.expect(r, remotejob.ExitRemoteFault)
	if !strings.Contains(r.stderr.String(), "キーチェーンを開けません") {
		t.Fatalf("stderr: %s", r.stderr.String())
	}
}

func TestFailureToStoreTheWorkerIsNotAnOutage(t *testing.T) {
	f := newFixture(t)
	f.outage(time.Hour, 20*time.Second)
	if err := os.MkdirAll(f.remote(), 0755); err != nil {
		t.Fatal(err)
	}
	// 別のMacの空きがないときと同じく、実行ファイルを置けなくする。
	if err := os.WriteFile(f.remote("workers"), nil, 0644); err != nil {
		t.Fatal(err)
	}
	r := f.run("", "remote", "--", "sh", "-c", `: > "$FIXTURE/ran"`)
	f.expect(r, remotejob.ExitRemoteFault)
	if f.has("ran") || !strings.Contains(r.stderr.String(), "実行ファイルを置けない") || exists(filepath.Join(f.root, ".git/scia-test-slots/remote-outage.json")) {
		t.Fatalf("stderr: %s", r.stderr.String())
	}
}

// 並んでいる間に同じworktreeのToolsが変わると、あとの依頼が、同じ場所のworkerをビルドし直す。
func TestWaitingRequestKeepsTheWorkerItWasMadeWith(t *testing.T) {
	f := newFixture(t)
	free := f.occupy("quick-1", "quick-2", "slot-1", "slot-2")
	first := f.start("", "remote", "--", "true")
	f.until("a connection", func() bool { return exists(f.remote("jobs")) })
	second := f.start("", "remote", "--", "true")
	f.until("the second ticket", func() bool { return len(f.waiting()) == 2 })
	f.write("DerivedData/tools/"+WorkerName+"-arm64", "built from later Tools")
	if err := os.RemoveAll(f.remote("workers")); err != nil {
		t.Fatal(err)
	}
	free()
	f.expect(f.wait(first), 0)
	f.expect(f.wait(second), 0)
}

func TestChecksRunInPlaceWithoutTheOtherMac(t *testing.T) {
	f := newFixture(t)
	if err := os.Remove(filepath.Join(f.root, ".git/scia-remote-test.conf")); err != nil {
		t.Fatal(err)
	}
	// 別のMacへは送れない中身でも、送らないので走る。
	if out, err := exec.Command("git", "init", "-q", filepath.Join(f.root, "nested")).CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	f.set("make", `case "$2" in check-here) sleep 0.5; exit 3 ;; esac`)
	r := f.start("", "dispatch", "check", "", "")
	f.until("make", func() bool { return strings.Contains(f.read("make-run"), "check-here") })
	if f.locked("local-1") || len(f.waiting()) != 0 {
		t.Error("took a slot or a turn")
	}
	f.expect(f.wait(r), 3)
}

func TestChecksOfEarlierCommits(t *testing.T) {
	f := newFixture(t)
	f.write("Makefile", "check-here:\n")
	f.expect(f.run("", "dispatch", "check", "", ""), 0)
	if strings.Contains(f.read("make-run"), "check-settings-compat") {
		t.Fatalf("make: %s", f.read("make-run"))
	}
	r := f.run("", "dispatch", "test", "", "")
	if r.code == 0 || !strings.Contains(r.stderr.String(), "test-hereがない") {
		t.Fatalf("exit %d: %s", r.code, r.stderr.String())
	}
}

func TestCoreFiltersReachSwiftTestUnchanged(t *testing.T) {
	f := newFixture(t)
	f.copyMakefile()
	if err := os.Remove(filepath.Join(f.dir, "bin/make")); err != nil {
		t.Fatal(err)
	}
	f.set("swift", `printf '%s\n' "$@" > "$FIXTURE/swift-args"
echo '✔ Test run with 1 test in 1 suite passed after 0.001 seconds.'`)
	f.expect(f.run("Packages", "remote", "test-core", "--filter", `It's$|b (c)\."d"`, "--filter=(?i)x"), 0)
	if !strings.HasSuffix(f.read("swift-args"), "\n--filter\nIt's$|b (c)\\.\"d\"\n--filter\n(?i)x\n") {
		t.Fatalf("swift test: %q", f.read("swift-args"))
	}
	// 一致するテストがない回を、通ったものとして返さない。
	f.set("swift", `echo 'warning: No matching test cases were run'`)
	f.expect(f.run("", "remote", "test-core", "--filter", "Missing"), 2)
	f.set("power", "Now drawing from 'Battery Power'")
	r := f.run("", "remote", "test-core", "--filter", "Missing")
	f.expect(r, 2)
	if !strings.Contains(r.stderr.String(), "このMacで走らせます") || !strings.Contains(r.stdout.String(), "1件も走っていません") {
		t.Fatalf("%s%s", r.stdout.String(), r.stderr.String())
	}
}

func TestRunsOnThisMacHaveATimeLimit(t *testing.T) {
	var stderr bytes.Buffer
	d := &dispatcher{ctx: t.Context(), stderr: &stderr}
	j := &job{local: func(d *dispatcher) error { return tool.WaitContext(d.ctx, exec.Command("sleep", "60")) }}
	j.request.Limit = 50 * time.Millisecond
	if err := d.runLimited(j); tool.Code(err) != remotejob.ExitTimeout || !strings.Contains(stderr.String(), "時間の上限") {
		t.Fatalf("%v: %s", err, stderr.String())
	}
	j.request.Limit = time.Minute
	j.local = func(d *dispatcher) error { return tool.ExitCode(3) }
	if err := d.runLimited(j); tool.Code(err) != 3 {
		t.Fatal(err)
	}
}

func TestRejectsArgumentsThatWouldRunSomethingElse(t *testing.T) {
	f := newFixture(t)
	for _, args := range [][]string{
		{"dispatch", "test-core", "", ""},
		{"remote", "test-core", "BackoffTests"},
		{"remote", "test-core", "--only", "BackoffTests"},
		{"remote", "test-core", "--filter"},
		{"remote", "check", "--filter", "BackoffTests"},
		{"remote", "swift", "test"},
		{"remote", "--"},
		{"remote", "--", "NAME=value"},
	} {
		if r := f.run("", args...); r.code == 0 {
			t.Errorf("accepted %v", args)
		}
	}
	if exists(f.remote()) || f.has("make-run") {
		t.Fatal("ran something")
	}
}

func TestLocalLeaseLifecycle(t *testing.T) {
	for _, tc := range []struct {
		name, held, lent string
		exit             int
		want             string
	}{
		{"borrowed", "", "Scia 1 stale", 0, "acquire --wait 0\nreset Scia 1\nrelease --numbered\n"},
		{"already held", "Scia 1", "Scia 1 ready", 0, "acquire --wait 0\n"},
		{"replaced expired lease", "Scia 2", "Scia 1 stale", 0, "acquire --wait 0\nreset Scia 1\nrelease --numbered\n"},
		{"failed test", "", "Scia 1 ready", 37, "acquire --wait 0\nrelease --numbered\n"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			root := t.TempDir()
			t.Chdir(root)
			t.Setenv("PATH", filepath.Join(root, "bin")+":"+os.Getenv("PATH"))
			t.Setenv("SCIA_STEP_LOG", filepath.Join(root, "steps"))
			t.Setenv("FIXTURE_HELD", tc.held)
			t.Setenv("FIXTURE_LENT", tc.lent)
			script(t, "Tools/run", `[ "$1" = sim ] || exit 90
shift
case "$1" in
leased) printf '%s\n' "$FIXTURE_HELD"; exit 0;;
acquire) printf '%s\n' "$FIXTURE_LENT";;
esac
printf '%s\n' "$*" >> operations`)
			script(t, "bin/make", fmt.Sprintf("printf '%%s\\n' \"$*\" >> make-args\nexit %d", tc.exit))
			d := dispatcher{ctx: context.Background()}
			if code := tool.Code(d.checkLocally("test")); code != tc.exit {
				t.Fatalf("exit %d", code)
			}
			data, err := os.ReadFile("operations")
			if err != nil {
				t.Fatal(err)
			}
			if string(data) != tc.want {
				t.Fatalf("operations: %q", data)
			}
			data, err = os.ReadFile("make-args")
			if err != nil {
				t.Fatal(err)
			}
			if string(data) != "--no-print-directory test-here SIM=Scia 1\n" {
				t.Fatalf("make: %q", data)
			}
		})
	}
}

func TestLegacyConfigExpansionAndArrays(t *testing.T) {
	path := filepath.Join(t.TempDir(), "config")
	t.Setenv("SCIA_CONFIG_TEST_KEY", "a key")
	if err := os.WriteFile(path, []byte("SCIA_REMOTE_HOST=runner\nSCIA_REMOTE_KEY=\"$SCIA_CONFIG_TEST_KEY\"\nSCIA_REMOTE_SIMS=('Scia 1' 'Scia 2')\n"), 0600); err != nil {
		t.Fatal(err)
	}
	conf, err := loadConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	if conf.host != "runner" || conf.key != "a key" || strings.Join(conf.sims, ",") != "Scia 1,Scia 2" {
		t.Fatalf("%+v", conf)
	}
}
