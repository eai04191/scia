package checkstamp

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
)

func git(args ...string) (string, error) {
	data, err := tool.Output("git", args...)
	return strings.TrimSpace(string(data)), err
}
func Tree() (string, error) {
	index, err := git("rev-parse", "--git-path", "index")
	if err != nil {
		return "", err
	}
	data, err := os.ReadFile(index)
	if err != nil {
		return "", err
	}
	f, err := os.CreateTemp("", "scia-index-")
	if err != nil {
		return "", err
	}
	defer os.Remove(f.Name())
	if _, err = f.Write(data); err != nil {
		f.Close()
		return "", err
	}
	if err = f.Close(); err != nil {
		return "", err
	}
	command := func(args ...string) ([]byte, error) {
		cmd := exec.Command("git", args...)
		cmd.Env = append(os.Environ(), "GIT_INDEX_FILE="+f.Name())
		cmd.Stderr = os.Stderr
		return cmd.Output()
	}
	if _, err = command("add", "-A"); err != nil {
		return "", err
	}
	out, err := command("write-tree")
	return strings.TrimSpace(string(out)), err
}
func stampDir(kind string) (string, error) {
	common, err := git("rev-parse", "--git-common-dir")
	return filepath.Join(common, "scia-check", kind), err
}
func exists(path string) bool { _, err := os.Stat(path); return err == nil }
func touch(path string) error {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY, 0666)
	if err != nil {
		return err
	}
	return f.Close()
}
func markdownPasses(base, commit string) (bool, error) {
	out, err := tool.Output("git", "diff", "--name-only", "-z", "--no-renames", "--diff-filter=AM", base, commit, "--", "*.md")
	if err != nil {
		return false, err
	}
	var files []string
	for _, f := range strings.Split(string(out), "\x00") {
		if f != "" {
			files = append(files, f)
		}
	}
	if len(files) == 0 {
		return true, nil
	}
	passed := true
	for _, name := range []string{"check-coined-words", "check-pause-comma"} {
		cmd := exec.Command(tool.Path("Tools/run"), append([]string{name, "--at", commit}, files...)...)
		cmd.Stdout = os.Stderr
		cmd.Stderr = os.Stderr
		if err = tool.Wait(cmd); err != nil {
			passed = false
		}
	}
	return passed, nil
}
func Run(args []string) error {
	if len(args) == 1 && args[0] == "tree" {
		tree, err := Tree()
		if err != nil {
			return err
		}
		fmt.Println(tree)
		return nil
	}
	if len(args) == 3 && (args[0] == "record" || args[0] == "record-remote") {
		kind, tree := args[1], args[2]
		if kind != "check" && kind != "test" {
			return fmt.Errorf("error: checkかtestを渡してください: %s", kind)
		}
		if args[0] == "record" {
			current, err := Tree()
			if err != nil {
				return err
			}
			if current != tree {
				return fmt.Errorf("error: make %sの途中で作業ツリーが変わったので、通ったものとして記録しません。もう一度make %sを走らせてください", kind, kind)
			}
		}
		dir, err := stampDir(kind)
		if err != nil {
			return err
		}
		if err = os.MkdirAll(dir, 0755); err != nil {
			return err
		}
		if err = touch(filepath.Join(dir, tree)); err != nil {
			return err
		}
		prefix := ""
		if args[0] == "record-remote" {
			prefix = "別のMacで"
		}
		fmt.Printf("%smake %sが通った中身（tree %s）を記録しました\n", prefix, kind, tree[:min(12, len(tree))])
		return nil
	}
	if len(args) >= 2 && len(args) <= 3 && args[0] == "missing" {
		commit := args[1]
		tree, err := git("rev-parse", commit+"^{tree}")
		if err != nil {
			return err
		}
		base, baseTree := "", ""
		if len(args) == 3 {
			base = args[2]
			baseTree, err = git("rev-parse", base+"^{tree}")
			if err != nil {
				return err
			}
		}
		checked, passed := false, false
		for _, kind := range []string{"check", "test"} {
			dir, err := stampDir(kind)
			if err != nil {
				return err
			}
			if exists(filepath.Join(dir, tree)) {
				continue
			}
			inherits := false
			if baseTree != "" && exists(filepath.Join(dir, baseTree)) {
				cmd := exec.Command("git", "diff", "--quiet", "--no-renames", base, commit, "--", ".", ":(exclude)*.md", ":(exclude)Packages/SciaCore/Sources/SciaCore/Auth/Resources/known-servers.txt")
				cmd.Stderr = os.Stderr
				err = cmd.Run()
				code := tool.Code(err)
				if code > 1 {
					return fmt.Errorf("error: %sと%sの違いを調べられませんでした: %w", base, commit, err)
				}
				if code == 0 {
					if !checked {
						passed, err = markdownPasses(base, commit)
						if err != nil {
							return err
						}
						checked = true
					}
					inherits = passed
				}
			}
			if inherits {
				if err = touch(filepath.Join(dir, tree)); err != nil {
					return err
				}
			} else {
				fmt.Println("make " + kind)
			}
		}
		return nil
	}
	return fmt.Errorf("使い方: Tools/run check-stamp tree | record <check|test> <tree> | record-remote <check|test> <tree> | missing <commit>")
}
