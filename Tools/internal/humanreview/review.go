package humanreview

import (
	"bufio"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
)

var files = []string{"FEATURES.md", "README.md"}

func git(args ...string) (string, error) {
	out, err := tool.Output("git", args...)
	return strings.TrimSpace(string(out)), err
}
func contentKey(commit, path string) string {
	out, err := exec.Command("git", "rev-parse", "-q", "--verify", commit+":"+path).Output()
	if err != nil {
		return path + "-deleted"
	}
	return path + "-" + strings.TrimSpace(string(out))
}
func missing(commit, base, dir string) ([]string, error) {
	var result []string
	for _, path := range files {
		key := contentKey(commit, path)
		if key == contentKey(base, path) {
			continue
		}
		if _, err := os.Stat(filepath.Join(dir, key)); os.IsNotExist(err) {
			result = append(result, path)
		} else if err != nil {
			return nil, err
		}
	}
	return result, nil
}
func Run(args []string) error {
	if len(args) < 2 || len(args) > 3 || (args[0] != "missing" && args[0] != "approve") {
		return fmt.Errorf("使い方: Tools/run human-review approve <commit> [<base>] | missing <commit> [<base>]")
	}
	commit, err := git("rev-parse", "--verify", args[1]+"^{commit}")
	if err != nil {
		return err
	}
	baseRef := "main"
	if len(args) == 3 {
		baseRef = args[2]
	}
	base, err := git("rev-parse", "--verify", baseRef+"^{commit}")
	if err != nil {
		return err
	}
	common, err := git("rev-parse", "--git-common-dir")
	if err != nil {
		return err
	}
	dir := filepath.Join(common, "scia-check/human-review")
	paths, err := missing(commit, base, dir)
	if err != nil {
		return err
	}
	if args[0] == "missing" {
		for _, path := range paths {
			fmt.Println(path)
		}
		return nil
	}
	if len(paths) == 0 {
		short, err := git("log", "-1", "--format=%h", commit)
		if err != nil {
			return err
		}
		baseShort, err := git("log", "-1", "--format=%h", base)
		if err != nil {
			return err
		}
		fmt.Printf("%s の FEATURES.md README.md は、承認済みか、%sと同じです\n", short, baseShort)
		return nil
	}
	// 承認はユーザーの端末からだけ読み、パイプの標準入力では受け付けない。
	tty, err := os.OpenFile("/dev/tty", os.O_RDWR, 0)
	if err != nil {
		return fmt.Errorf("error: 端末を開けませんでした。承認は、ユーザーが自分の端末で走らせてください")
	}
	defer tty.Close()
	diff := exec.Command("git", append([]string{"--no-pager", "diff", "--color=always", base, commit, "--"}, paths...)...)
	diff.Stdout = tty
	diff.Stderr = os.Stderr
	if err := tool.Wait(diff); err != nil {
		return err
	}
	summary, err := git("log", "-1", "--format=%h %s", commit)
	if err != nil {
		return err
	}
	if _, err := fmt.Fprintf(tty, "%s の %s の変更を承認しますか？ [y/N] ", summary, strings.Join(paths, " ")); err != nil {
		return err
	}
	answer, err := bufio.NewReader(tty).ReadString('\n')
	if err != nil {
		return err
	}
	answer = strings.TrimSpace(answer)
	if answer != "y" && answer != "Y" {
		fmt.Println("承認しませんでした")
		return tool.ExitCode(1)
	}
	if err := os.MkdirAll(dir, 0755); err != nil {
		return err
	}
	for _, path := range paths {
		if err := os.WriteFile(filepath.Join(dir, contentKey(commit, path)), nil, 0644); err != nil {
			return err
		}
	}
	fmt.Println("承認しました")
	return nil
}
