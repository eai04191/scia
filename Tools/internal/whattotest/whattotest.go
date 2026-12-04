package whattotest

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"unicode/utf16"

	"scia.tools/internal/tool"
)

const noChanges = "今回のアップデートでは、利用者向けの変更はありません。"
const summaryLead = "以下は変更を確認したAIによる要約です:"
const knownServers = "Packages/SciaCore/Sources/SciaCore/Auth/Resources/known-servers.txt"
const excludeServers = ":(exclude,top,literal)" + knownServers

// 前後のソースはgitの履歴を含まない。変更一覧とパッチは、開発用の変更も含めて同じ範囲から取る。
func prepare(base, head, dir string) error {
	if err := os.Mkdir(dir, 0700); err != nil {
		return err
	}
	for _, file := range []struct{ name, format string }{{"files.txt", "--name-status"}, {"changes.diff", "--patch"}} {
		data, err := tool.Output("git", "diff", "--no-ext-diff", "--no-textconv", "--no-renames", file.format, base, head, "--", ".", excludeServers)
		if err != nil {
			return err
		}
		if err := os.WriteFile(filepath.Join(dir, file.name), data, 0600); err != nil {
			return err
		}
		if len(data) == 0 {
			return nil
		}
	}
	for _, snapshot := range []struct{ name, rev string }{{"before", base}, {"after", head}} {
		if err := exportSnapshot(snapshot.rev, filepath.Join(dir, snapshot.name)); err != nil {
			return err
		}
	}
	return nil
}

func exportSnapshot(rev, dir string) error {
	names, err := tool.Output("git", "ls-tree", "-z", "--name-only", rev, "--", "App", "Packages", "ShareExtension", "AppTests", "AppUITests", "AppSystemUITests", "FEATURES.md", "docs")
	if err != nil {
		return err
	}
	if err := os.Mkdir(dir, 0700); err != nil || len(names) == 0 {
		return err
	}
	archive := dir + ".tar"
	defer os.Remove(archive)
	args := []string{"archive", "--output=" + archive, rev, "--"}
	args = append(args, strings.Split(strings.TrimSuffix(string(names), "\x00"), "\x00")...)
	if err := tool.Run("git", append(args, excludeServers)...); err != nil {
		return err
	}
	return tool.Run("tar", "-xf", archive, "-C", dir)
}

type notes struct {
	Features []string `json:"features"`
	Fixes    []string `json:"fixes"`
}

func render(raw []byte, url string, limit int) (string, error) {
	var n notes
	if err := json.Unmarshal(raw, &n); err != nil {
		return "", err
	}
	if n.Features == nil || n.Fixes == nil {
		return "", fmt.Errorf("What to Testの生成結果にfeaturesかfixesがない")
	}
	var lines []string
	for _, section := range []struct {
		title   string
		entries []string
	}{{"新機能・改善", n.Features}, {"不具合修正", n.Fixes}} {
		for i, entry := range section.entries {
			entry = strings.TrimSpace(entry)
			if entry == "" || strings.ContainsAny(entry, "\r\n") {
				return "", fmt.Errorf("What to Testの項目が空か、改行を含んでいる")
			}
			line := "・" + entry
			if i == 0 {
				line = section.title + "\n" + line
				if len(lines) > 0 {
					line = "\n" + line
				}
			}
			lines = append(lines, line)
		}
	}
	link := "GitHubで見る: " + url
	if len(lines) == 0 {
		return link + "\n\n" + noChanges, nil
	}
	header := link + "\n\n" + summaryLead
	for shown := len(lines); shown >= 0; shown-- {
		parts := []string{header}
		if shown > 0 {
			parts = append(parts, strings.Join(lines[:shown], "\n"))
		}
		if rest := len(lines) - shown; rest > 0 {
			parts = append(parts, fmt.Sprintf("ほか%d件はGitHubで確認できます。", rest))
		}
		result := strings.Join(parts, "\n\n")
		if len(utf16.Encode([]rune(result))) <= limit {
			return result, nil
		}
	}
	return "", fmt.Errorf("What to Testの比較ページのURLが上限を超えている")
}

func Run(args []string) error {
	if handled, err := tool.SelfTest(args, "whattotest", "self-test OK"); handled {
		return err
	}
	if len(args) == 4 && args[0] == "prepare" {
		return prepare(args[1], args[2], args[3])
	}
	if len(args) == 3 && args[0] == "render" {
		raw, err := os.ReadFile(args[1])
		if err != nil {
			return err
		}
		result, err := render(raw, args[2], 4000)
		if err != nil {
			return err
		}
		_, err = fmt.Fprintln(os.Stdout, result)
		return err
	}
	return fmt.Errorf("使い方: what-to-test prepare <前回のSHA> <今回のSHA> <資料の保存先> | render <生成結果のJSON> <比較ページのURL>")
}
