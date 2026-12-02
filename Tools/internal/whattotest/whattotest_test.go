package whattotest

import (
	"fmt"
	"strings"
	"testing"
	"unicode/utf16"
)

func TestCompose(t *testing.T) {
	s, err := Compose([]string{"feat: A", "fix(dev): B", "chore: C", "fix(timeline): D", "perf!: E", "feat(dev): F", "feature: G"}, "URL", 4000)
	if err != nil || s != "GitHubで見る: URL\n\n前回のリリースから、1件の機能追加、1件の修正、1件のパフォーマンス改善が含まれています。\n\n* feat: A\n* fix(timeline): D\n* perf!: E\n" {
		t.Fatalf("%q %v", s, err)
	}
	var subjects []string
	for i := 0; i < 500; i++ {
		subjects = append(subjects, fmt.Sprintf("feat: 😀項目%03d", i))
	}
	s, err = Compose(subjects, "URL", 4000)
	if err != nil || len(utf16.Encode([]rune(s))) > 4000 {
		t.Fatalf("limit: %v", err)
	}
	shown := strings.Count(s, "* feat:")
	if !strings.HasSuffix(s, fmt.Sprintf("* ほか%d件はGitHubで確認できます\n", 500-shown)) || !strings.Contains(s, "* feat: 😀項目000\n") {
		t.Fatal(s)
	}
	if _, err = Compose(subjects, strings.Repeat("x", 4000), 4000); err == nil {
		t.Fatal("oversized header accepted")
	}
	s, err = Compose([]string{"chore: C"}, "URL", 4000)
	if err != nil || !strings.Contains(s, "変更はありません") {
		t.Fatalf("%q %v", s, err)
	}
}
