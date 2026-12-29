package whattotest

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"unicode/utf16"
)

func TestRender(t *testing.T) {
	for _, tc := range []struct{ raw, want string }{
		{`{"features":["メディアを表示できます。"],"fixes":["チップの位置を修正しました。"]}`, "GitHubで見る: URL\n\n以下は変更を確認したAIによる要約です:\n\n新機能・改善\n・メディアを表示できます。\n\n不具合修正\n・チップの位置を修正しました。"},
		{`{"features":[],"fixes":["修正"]}`, "GitHubで見る: URL\n\n以下は変更を確認したAIによる要約です:\n\n不具合修正\n・修正"},
		{`{"features":[],"fixes":[]}`, "GitHubで見る: URL\n\n" + noChanges},
	} {
		got, err := render([]byte(tc.raw), "URL", 4000)
		if err != nil || got != tc.want {
			t.Fatalf("render(%s) = %q, %v", tc.raw, got, err)
		}
	}
	for _, raw := range []string{"", "{}", `{"features":null,"fixes":[]}`, `{"features":[""],"fixes":[]}`, `{"features":[],"fixes":["1\n2"]}`} {
		if _, err := render([]byte(raw), "URL", 4000); err == nil {
			t.Errorf("accepted %q", raw)
		}
	}
}

func TestLengthLimitKeepsWholeItemsAndCountsEmoji(t *testing.T) {
	raw := []byte(`{"features":["😀😀"],"fixes":["` + strings.Repeat("😀", 1990) + `"]}`)
	got, err := render(raw, "URL", 4000)
	if err != nil || got != "GitHubで見る: URL\n\n以下は変更を確認したAIによる要約です:\n\n新機能・改善\n・😀😀\n\nほか1件はGitHubで確認できます。" || len(utf16.Encode([]rune(got))) > 4000 {
		t.Fatalf("got %q, %v", got, err)
	}
	if _, err := render(raw, strings.Repeat("a", 4000), 4000); err == nil {
		t.Fatal("accepted an oversized header")
	}
}

func TestPrepareUsesBuildSnapshotsAndExcludesServerList(t *testing.T) {
	repo := t.TempDir()
	t.Chdir(repo)
	git := func(args ...string) string {
		t.Helper()
		out, err := exec.Command("git", args...).CombinedOutput()
		if err != nil {
			t.Fatalf("git %v: %s, %v", args, out, err)
		}
		return strings.TrimSpace(string(out))
	}
	write := func(path, value string) {
		t.Helper()
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(value), 0644); err != nil {
			t.Fatal(err)
		}
	}
	commit := func() string {
		t.Helper()
		git("add", ".")
		git("-c", "user.name=Test", "-c", "user.email=test@example.org", "-c", "commit.gpgsign=false", "commit", "-m", "hidden-subject")
		return git("rev-parse", "HEAD")
	}
	git("init")
	write("App/Screen.swift", "before\n")
	write(knownServers, "hidden-server-A\n")
	base := commit()
	write(knownServers, "hidden-server-B\n")
	onlyServers := commit()
	dir := filepath.Join(t.TempDir(), "only-servers")
	if err := prepare(base, onlyServers, dir); err != nil {
		t.Fatal(err)
	}
	read := func(path string) string {
		t.Helper()
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		return string(data)
	}
	if read(filepath.Join(dir, "files.txt")) != "" {
		t.Fatal("known-servers triggered generation")
	}
	write("App/Screen.swift", "after\n")
	write("FEATURES.md", "機能一覧\n")
	head := commit()
	write("App/Screen.swift", "uncommitted\n")
	dir = filepath.Join(t.TempDir(), "mixed")
	if err := prepare(base, head, dir); err != nil {
		t.Fatal(err)
	}
	diff := read(filepath.Join(dir, "changes.diff"))
	if !strings.Contains(diff, "-before\n+after") || !strings.Contains(diff, "機能一覧") || strings.Contains(diff, "hidden-") || strings.Contains(read(filepath.Join(dir, "files.txt")), knownServers) {
		t.Fatalf("unexpected build diff: %s", diff)
	}
	for snapshot, expected := range map[string]string{"before": "before\n", "after": "after\n"} {
		if read(filepath.Join(dir, snapshot, "App/Screen.swift")) != expected {
			t.Fatal(snapshot)
		}
		if _, err := os.Stat(filepath.Join(dir, snapshot, knownServers)); !os.IsNotExist(err) {
			t.Fatalf("%s contains server list: %v", snapshot, err)
		}
	}
}

func TestMatchesRequiresBothCommitsAndUsableNotes(t *testing.T) {
	saved := []byte(`{"base":"prev","head":"now","features":[],"fixes":["修正"]}`)
	if !matches(saved, "prev", "now") || matches(saved, "older", "now") || matches(saved, "prev", "next") {
		t.Fatal("the comparison must match exactly")
	}
	for _, raw := range []string{"", "broken", `{"features":[],"fixes":[]}`, `{"base":"prev","head":"now","features":[]}`, `{"base":"prev","head":"now","features":[],"fixes":[" "]}`} {
		if matches([]byte(raw), "prev", "now") {
			t.Fatalf("accepted %q", raw)
		}
	}
}
