package remoteworker

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func git(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", args...)
	cmd.Dir = dir
	data, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %v: %v: %s", args, err, data)
	}
	return strings.TrimSpace(string(data))
}
func TestPrepareChecksTransferredTreeAndKeepsUnchangedMtime(t *testing.T) {
	home := t.TempDir()
	source := filepath.Join(home, "source")
	os.MkdirAll(filepath.Join(source, "Config"), 0755)
	for name, contents := range map[string]string{".gitignore": "Config/Local.xcconfig\nConfig/CacheLocal.xcconfig\n", "Config/shared": "fixture", "unchanged": "same"} {
		if err := os.WriteFile(filepath.Join(source, name), []byte(contents), 0644); err != nil {
			t.Fatal(err)
		}
	}
	git(t, source, "init", "-q", "-b", "main")
	git(t, source, "add", ".")
	tree := git(t, source, "write-tree")
	data, err := exec.Command("git", "-C", source, "archive", tree).Output()
	if err != nil {
		t.Fatal(err)
	}
	archive, err := os.CreateTemp(home, "archive-")
	if err != nil {
		t.Fatal(err)
	}
	defer archive.Close()
	archive.Write(data)
	t.Chdir(home)
	t.Setenv("SCIA_TOOLS_ROOT", "")
	t.Setenv("SCIA_STEP_LOG", "")
	previous := os.Stdin
	os.Stdin = archive
	defer func() { os.Stdin = previous }()
	w := worker{ctx: context.Background(), home: home, work: filepath.Join(home, "scia/tree-1"), tree: tree, id: "fixture", team: "TEAM123", copyName: "queue"}
	os.MkdirAll(w.base("logs"), 0755)
	for i := 0; i < 2; i++ {
		if _, err := archive.Seek(0, 0); err != nil {
			t.Fatal(err)
		}
		if err := w.prepare(); err != nil {
			t.Fatal(err)
		}
		if got := git(t, w.work, "write-tree"); got != tree {
			t.Fatalf("tree: %s != %s", got, tree)
		}
		if i == 0 {
			when := time.Unix(100, 0)
			if err := os.Chtimes(filepath.Join(w.work, "unchanged"), when, when); err != nil {
				t.Fatal(err)
			}
		}
	}
	info, err := os.Stat(filepath.Join(w.work, "unchanged"))
	if err != nil {
		t.Fatal(err)
	}
	if info.ModTime().Unix() != 100 {
		t.Fatal("unchanged file was rewritten")
	}
	team, err := os.ReadFile(filepath.Join(w.work, "Config/Local.xcconfig"))
	if err != nil {
		t.Fatal(err)
	}
	if string(team) != "DEVELOPMENT_TEAM = TEAM123\n" {
		t.Fatalf("team: %q", team)
	}
	w.tree = strings.Repeat("0", 40)
	archive.Seek(0, 0)
	if err := w.prepare(); err == nil || !strings.Contains(err.Error(), "treeが違います") {
		t.Fatalf("accepted wrong tree: %v", err)
	}
}
func TestFailedResultsOnlyIncludeCurrentRun(t *testing.T) {
	home := t.TempDir()
	w := worker{ctx: context.Background(), home: home, work: filepath.Join(home, "work"), id: "fixture", started: time.Unix(100, 0)}
	for name, when := range map[string]int64{"test-logs/failed-old/output": 50, "test-logs/failed-new/output": 150, "check-rest.log": 150, "check-logs/old.log": 50, "check-logs/new.log": 150} {
		path := filepath.Join(w.work, "DerivedData", name)
		os.MkdirAll(filepath.Dir(path), 0755)
		os.WriteFile(path, []byte(name), 0644)
		os.Chtimes(path, time.Unix(when, 0), time.Unix(when, 0))
		if strings.HasPrefix(name, "test-logs") {
			os.Chtimes(filepath.Dir(path), time.Unix(when, 0), time.Unix(when, 0))
		}
	}
	w.log = filepath.Join(home, "make.log")
	os.WriteFile(w.log, []byte("failure"), 0644)
	if err := w.saveFailure(); err != nil {
		t.Fatal(err)
	}
	result := w.base("results", w.id)
	for _, name := range []string{"failed-new/output", "remote-output-fixture/make.log", "remote-output-fixture/new.log", "remote-output-fixture/check-rest.log"} {
		if !exists(filepath.Join(result, name)) {
			t.Errorf("missing %s", name)
		}
	}
	for _, name := range []string{"failed-old", "remote-output-fixture/old.log"} {
		if exists(filepath.Join(result, name)) {
			t.Errorf("copied stale %s", name)
		}
	}
}

func writeSized(t *testing.T, path string, size int64) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatal(err)
	}
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	// diskUsageは実際に使うブロックで数えるので、穴のあるファイルにせず中身を書く。
	if _, err := f.Write(make([]byte, size)); err != nil {
		t.Fatal(err)
	}
}

const testLimit = 1 << 20

func TestTrimDerivedDataOnlyOverLimit(t *testing.T) {
	for _, c := range []struct {
		name    string
		size    int64
		removed bool
	}{
		{name: "上限未満なら差分ビルドのために残す", size: testLimit / 2},
		{name: "上限を超えたら消す", size: testLimit, removed: true},
	} {
		t.Run(c.name, func(t *testing.T) {
			w := worker{work: t.TempDir()}
			writeSized(t, filepath.Join(w.work, "DerivedData/Build/products"), c.size)
			writeSized(t, filepath.Join(w.work, "Sources/kept"), 1)
			if err := w.trimDerivedData(testLimit); err != nil {
				t.Fatal(err)
			}
			if exists(filepath.Join(w.work, "DerivedData")) == c.removed {
				t.Errorf("DerivedData removed: %v", !c.removed)
			}
			if !exists(filepath.Join(w.work, "Sources/kept")) {
				t.Error("removed outside DerivedData")
			}
		})
	}
}
