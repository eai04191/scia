package refguard

import (
	"bufio"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
)

type guard struct{ main, launcher string }

func git(args ...string) (string, error) {
	data, err := tool.Output("git", args...)
	return strings.TrimSpace(string(data)), err
}
func ancestor(a, b string) bool {
	return exec.Command("git", "merge-base", "--is-ancestor", a, b).Run() == nil
}
func (g guard) missing(program, commit string) (string, error) {
	args := []string{program, "missing", commit}
	if g.main != "" {
		args = append(args, g.main)
	}
	data, err := tool.Output(g.launcher, args...)
	return strings.TrimSpace(string(data)), err
}
func (g guard) check(commit string) error {
	short, err := git("log", "-1", "--format=%h", commit)
	if err != nil {
		return err
	}
	missing, err := g.missing("check-stamp", commit)
	if err != nil {
		return fmt.Errorf("error: %s check-stamp で、%sの中身が検証済みかを調べられなかったので、mainに入れません", g.launcher, short)
	}
	summary, err := git("log", "-1", "--format=%h %s", commit)
	if err != nil {
		return err
	}
	if missing != "" {
		steps := strings.ReplaceAll(missing, "\n", "と")
		return fmt.Errorf("error: %s の中身は、%sが通っていないので、mainに入れません。このcommitをcheckoutしたworktreeで%sを通してから、入れ直してください", summary, steps, steps)
	}
	if g.main == "" {
		return nil
	}
	missing, err = g.missing("human-review", commit)
	if err != nil {
		return fmt.Errorf("error: %s human-review で、%sの中身が承認済みかを調べられなかったので、mainに入れません", g.launcher, short)
	}
	if missing != "" {
		return fmt.Errorf("error: %s の%sの変更は、人が承認していないので、mainに入れません。ユーザーが自分の端末で Tools/run human-review approve %s を走らせて承認してから、入れ直してください", summary, strings.ReplaceAll(missing, "\n", "と"), short)
	}
	return nil
}
func targets() []string {
	action := os.Getenv("GIT_REFLOG_ACTION")
	var refs []string
	if strings.HasPrefix(action, "merge ") {
		refs = strings.Fields(strings.TrimPrefix(action, "merge "))
	} else if action == "pull" || strings.HasPrefix(action, "pull ") {
		refs = []string{"FETCH_HEAD"}
	}
	var result []string
	for _, ref := range refs {
		if strings.HasPrefix(ref, "-") {
			continue
		}
		data, err := exec.Command("git", "rev-parse", "-q", "--verify", ref+"^{commit}").Output()
		if err == nil {
			result = append(result, strings.TrimSpace(string(data)))
		}
	}
	return result
}
func Run(args []string) error {
	if len(args) == 0 || args[0] != "prepared" {
		return nil
	}
	common, err := git("rev-parse", "--path-format=absolute", "--git-common-dir")
	if err != nil {
		return err
	}
	main, _ := git("rev-parse", "-q", "--verify", "refs/heads/main")
	g := guard{main, filepath.Join(common, "../Tools/run")}
	scanner := bufio.NewScanner(os.Stdin)
	for scanner.Scan() {
		fields := strings.Fields(scanner.Text())
		if len(fields) != 3 {
			return fmt.Errorf("invalid reference transaction: %q", scanner.Text())
		}
		new, ref := fields[1], fields[2]
		switch ref {
		case "ORIG_HEAD":
			head, _ := git("symbolic-ref", "-q", "HEAD")
			if head != "refs/heads/main" {
				continue
			}
			for _, target := range targets() {
				if ancestor(target, "HEAD") {
					continue
				}
				if !ancestor("HEAD", target) {
					short, err := git("log", "-1", "--format=%h", target)
					if err != nil {
						return err
					}
					return fmt.Errorf("error: mainへはfast-forwardでだけ入れます。%sをmainへrebaseし、make checkとmake testを通してから入れ直してください", short)
				}
				if err := g.check(target); err != nil {
					return err
				}
			}
		case "refs/heads/main":
			if strings.Trim(new, "0") == "" {
				continue
			}
			if main != "" && ancestor(new, main) {
				continue
			}
			if err := g.check(new); err != nil {
				return err
			}
		}
	}
	return scanner.Err()
}
