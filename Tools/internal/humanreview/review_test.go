package humanreview

import (
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func gitTest(t *testing.T, args ...string) string {
	t.Helper()
	out, err := exec.Command("git", args...).CombinedOutput()
	if err != nil {
		t.Fatalf("git %v: %v %s", args, err, out)
	}
	return strings.TrimSpace(string(out))
}
func TestMissingUsesBlobsAndTracksDeletion(t *testing.T) {
	t.Chdir(t.TempDir())
	gitTest(t, "init", "-q", "-b", "main")
	gitTest(t, "config", "user.name", "Review fixture")
	gitTest(t, "config", "user.email", "fixture@example.invalid")
	for _, path := range files {
		if err := os.WriteFile(path, []byte("before\n"), 0644); err != nil {
			t.Fatal(err)
		}
	}
	gitTest(t, "add", ".")
	gitTest(t, "commit", "-qm", "base")
	base := gitTest(t, "rev-parse", "HEAD")
	os.WriteFile("README.md", []byte("after\n"), 0644)
	gitTest(t, "commit", "-qam", "change")
	changed := gitTest(t, "rev-parse", "HEAD")
	dir := filepath.Join(".git", "scia-check/human-review")
	os.MkdirAll(dir, 0755)
	got, err := missing(changed, base, dir)
	if err != nil || !slices.Equal(got, []string{"README.md"}) {
		t.Fatalf("%v %v", got, err)
	}
	// 承認の記録をfixtureとして置き、commitのIDが変わっても同じblobなら引き継ぐことを確かめる。
	os.WriteFile(filepath.Join(dir, contentKey(changed, "README.md")), nil, 0644)
	gitTest(t, "commit", "--allow-empty", "-qm", "different commit")
	got, err = missing("HEAD", base, dir)
	if err != nil || len(got) != 0 {
		t.Fatalf("%v %v", got, err)
	}
	os.Remove("README.md")
	gitTest(t, "commit", "-qam", "delete")
	got, err = missing("HEAD", base, dir)
	if err != nil || !slices.Equal(got, []string{"README.md"}) {
		t.Fatalf("%v %v", got, err)
	}
	if contentKey("HEAD", "README.md") != "README.md-deleted" {
		t.Fatal("deletion key changed")
	}
}
