package checkstamp

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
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
