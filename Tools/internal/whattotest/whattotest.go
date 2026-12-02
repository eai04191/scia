package whattotest

import (
	"fmt"
	"os"
	"regexp"
	"scia.tools/internal/tool"
	"strings"
	"unicode/utf16"
)

var userFacing = regexp.MustCompile(`^(feat|fix|perf)(\(([^)]*)\))?!?: `)

func Compose(subjects []string, url string, limit int) (string, error) {
	counts := map[string]int{}
	var lines []string
	for _, s := range subjects {
		m := userFacing.FindStringSubmatch(s)
		if m != nil && m[3] != "dev" {
			counts[m[1]]++
			lines = append(lines, "* "+s+"\n")
		}
	}
	if len(lines) == 0 {
		return "GitHubで見る: " + url + "\n\n前回のリリースから、使う人に見える変更はありません。\n", nil
	}
	var kinds []string
	for _, k := range [][2]string{{"feat", "機能追加"}, {"fix", "修正"}, {"perf", "パフォーマンス改善"}} {
		if n := counts[k[0]]; n > 0 {
			kinds = append(kinds, fmt.Sprintf("%d件の%s", n, k[1]))
		}
	}
	prefix := "GitHubで見る: " + url + "\n\n前回のリリースから、" + strings.Join(kinds, "、") + "が含まれています。\n\n"
	for shown := len(lines); shown >= 0; shown-- {
		tail := ""
		if rest := len(lines) - shown; rest > 0 {
			tail = fmt.Sprintf("* ほか%d件はGitHubで確認できます\n", rest)
		}
		result := prefix + strings.Join(lines[:shown], "") + tail
		if len(utf16.Encode([]rune(result))) <= limit {
			return result, nil
		}
	}
	return "", fmt.Errorf("what-to-test: 比較ページのURLと件数だけで上限を超える")
}
func Run(args []string) error {
	if handled, err := tool.SelfTest(args, "whattotest", "self-test OK"); handled {
		return err
	}
	if len(args) != 3 {
		return fmt.Errorf("使い方: Tools/run what-to-test <前に上げたcommit> <今のcommit> <リポジトリのURL>")
	}
	log, err := tool.Output("git", "log", "--reverse", "--format=%s", args[0]+".."+args[1])
	if err != nil {
		return err
	}
	result, err := Compose(strings.Split(strings.TrimSuffix(string(log), "\n"), "\n"), args[2]+"/compare/"+args[0]+"..."+args[1], 4000)
	if err != nil {
		return err
	}
	_, err = fmt.Fprint(os.Stdout, result)
	return err
}
