package checkstamp

import (
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/remotejob"
	"strings"
	"testing"
	"time"
)

var testRoot, testBin string

func TestMain(m *testing.M) {
	root, err := filepath.Abs("../../..")
	if err != nil {
		panic(err)
	}
	testRoot = root
	testBin, err = os.MkdirTemp("", "scia-stamp-tests-")
	if err != nil {
		panic(err)
	}
	for _, name := range []string{"check-stamp", "check-coined-words", "check-pause-comma"} {
		cmd := exec.Command("go", "build", "-o", filepath.Join(testBin, name), "../../cmd/"+name)
		cmd.Stdout = os.Stdout
		cmd.Stderr = os.Stderr
		if err := cmd.Run(); err != nil {
			os.RemoveAll(testBin)
			panic(err)
		}
	}
	code := m.Run()
	os.RemoveAll(testBin)
	os.Exit(code)
}
func testGit(t *testing.T, args ...string) string {
	t.Helper()
	data, err := exec.Command("git", args...).CombinedOutput()
	if err != nil {
		t.Fatalf("git %v: %v: %s", args, err, data)
	}
	return strings.TrimSpace(string(data))
}
func TestMarkdownInheritance(t *testing.T) {
	for _, tc := range []struct {
		name, text string
		pass       bool
	}{{"allowed", "再読み込みしてから再描画する\n", true}, {"coined", "読み直してから描き直す\n", false}, {"pause", "成功は、画面の変化で見えないときだけ知らせる\n", false}} { // coined-words: allow
		t.Run(tc.name, func(t *testing.T) {
			root := t.TempDir()
			t.Chdir(root)
			testGit(t, "init", "-q", "-b", "main")
			testGit(t, "config", "user.name", "Workflow test")
			testGit(t, "config", "user.email", "workflow@example.invalid")
			os.Mkdir("Tools", 0755)
			data, err := os.ReadFile(filepath.Join(testRoot, "Tools/coined-words.json"))
			if err != nil {
				t.Fatal(err)
			}
			os.WriteFile("Tools/coined-words.json", data, 0644)
			os.WriteFile("Tools/run", []byte("#!/bin/sh\nname=$1\nshift\nexec \"$SCIA_TEST_BIN/$name\" \"$@\"\n"), 0755)
			os.WriteFile("notes.md", []byte("再読み込みする\n"), 0644)
			testGit(t, "add", ".")
			testGit(t, "commit", "-qm", "base")
			base := testGit(t, "rev-parse", "HEAD")
			tree := testGit(t, "rev-parse", "HEAD^{tree}")
			for _, kind := range []string{"check", "test"} {
				dir := filepath.Join(".git/scia-check", kind)
				os.MkdirAll(dir, 0755)
				os.WriteFile(filepath.Join(dir, tree), nil, 0644)
			}
			os.WriteFile("notes.md", []byte(tc.text), 0644)
			testGit(t, "commit", "-qam", "markdown")
			cmd := exec.Command(filepath.Join(testBin, "check-stamp"), "missing", "HEAD", base)
			cmd.Env = append(os.Environ(), "SCIA_TOOLS_ROOT="+root, "SCIA_TEST_BIN="+testBin)
			var stderr strings.Builder
			cmd.Stderr = &stderr
			out, err := cmd.Output()
			if err != nil {
				t.Fatalf("%v: %s", err, stderr.String())
			}
			want := "make check\nmake test\n"
			if tc.pass {
				want = ""
			}
			if string(out) != want {
				t.Fatalf("output %q: %s", out, stderr.String())
			}
			if !tc.pass && !strings.Contains(stderr.String(), "notes.md:1:") {
				t.Fatalf("missing diagnostic: %s", stderr.String())
			}
		})
	}
}
func TestTreeDoesNotChangeStaging(t *testing.T) {
	t.Chdir(t.TempDir())
	testGit(t, "init", "-q")
	os.WriteFile("staged", []byte("old"), 0644)
	testGit(t, "add", ".")
	before := testGit(t, "write-tree")
	os.WriteFile("staged", []byte("new"), 0644)
	os.WriteFile("untracked", []byte("new"), 0644)
	tree, err := Tree()
	if err != nil {
		t.Fatal(err)
	}
	if tree == before {
		t.Fatal("working edits not included")
	}
	if testGit(t, "write-tree") != before {
		t.Fatal("staging changed")
	}
	if got := testGit(t, "show", tree+":untracked"); got != "new" {
		t.Fatalf("untracked: %q", got)
	}
}

// gitは、indexと同じ秒に変わったファイルだけを、更新日時と長さが同じでも中身まで見る。
func TestTreeSeesAnEditInTheSameSecondAsTheIndex(t *testing.T) {
	t.Chdir(t.TempDir())
	testGit(t, "init", "-q")
	// ファイルの状態が変わった時刻は、過去にできない。
	testGit(t, "config", "core.trustctime", "false")
	second := time.Now().Add(-time.Hour).Truncate(time.Second)
	write := func(contents string) {
		t.Helper()
		if err := errors.Join(os.WriteFile("same length", []byte(contents), 0644), os.Chtimes("same length", second, second)); err != nil {
			t.Fatal(err)
		}
	}
	write("old")
	testGit(t, "add", ".")
	if err := os.Chtimes(".git/index", second, second); err != nil {
		t.Fatal(err)
	}
	write("new")
	tree, err := Tree()
	if err != nil {
		t.Fatal(err)
	}
	if got := testGit(t, "show", tree+":same length"); got != "new" {
		t.Fatalf("tree has %q", got)
	}
}

func TestTreeCompiledElsewhereIsTheOneThatWasSent(t *testing.T) {
	t.Chdir(t.TempDir())
	testGit(t, "init", "-q")
	os.WriteFile("now", nil, 0644)
	route := remotejob.Route{Directory: t.TempDir(), Contents: &remotejob.Contents{Tree: "sent"}}
	expect := func(want string) {
		t.Helper()
		data, err := json.Marshal(route)
		if err != nil {
			t.Fatal(err)
		}
		t.Setenv(remotejob.RouteVariable, string(data))
		if tree, err := Tree(); tree != want || err != nil {
			t.Fatalf("%q %v, want %q", tree, err, want)
		}
	}
	expect("sent")
	if err := route.CompileHere(); err != nil {
		t.Fatal(err)
	}
	testGit(t, "add", ".")
	expect(testGit(t, "write-tree"))
	route.Contents = nil
	expect(testGit(t, "write-tree"))
}

// 走らせている間に、あとに頼んだビルドのアプリが届くと、どちらのアプリをテストしたのかは分からない。
func TestTestsOfAnAppThatWasReplacedAreNotRecorded(t *testing.T) {
	t.Chdir(t.TempDir())
	testGit(t, "init", "-q")
	requested := time.Now().Add(-time.Minute)
	data, err := json.Marshal(remotejob.Route{Directory: t.TempDir(), Contents: &remotejob.Contents{Requested: requested, Tree: "sent"}})
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv(remotejob.RouteVariable, string(data))
	const app = "DerivedData/Build/Products/Debug-iphonesimulator/Scia.app"
	if err := os.MkdirAll(app, 0755); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		date     time.Time
		recorded bool
	}{{requested.Add(time.Second), false}, {requested, true}} {
		if err := os.Chtimes(app, tc.date, tc.date); err != nil {
			t.Fatal(err)
		}
		err := Run([]string{"record", "test", "sent", "DerivedData"})
		if recorded := exists(".git/scia-check/test/sent"); recorded != tc.recorded || (err == nil) != tc.recorded {
			t.Errorf("app of %v: recorded %v, %v", tc.date.Sub(requested), recorded, err)
		}
	}
}

// 入口は共有の.gitに1つだけあり、前のcommitをcheckoutした作業ツリーのツールにも、同じものを渡す。前のツールは、treeをいちばん上から読む。
func TestRouteIsReadByToolsOfEarlierCommits(t *testing.T) {
	data, err := json.Marshal(remotejob.Route{Contents: &remotejob.Contents{Tree: "sent"}})
	if err != nil {
		t.Fatal(err)
	}
	var earlier struct{ Tree string }
	if err := json.Unmarshal(data, &earlier); err != nil || earlier.Tree != "sent" {
		t.Fatalf("%s: %v", data, err)
	}
}
