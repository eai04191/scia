package checkstamp

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"strings"
)

func git(args ...string) (string, error) {
	data, err := tool.Output("git", args...)
	return strings.TrimSpace(string(data)), err
}

// Tree は、確かめている中身のtreeを返す。別のMacでコンパイルした回では、送ったときの中身。
func Tree() (string, error) {
	route, _, err := remotejob.CurrentRoute()
	if err != nil {
		return "", err
	}
	if tree := route.CompiledTree(); tree != "" {
		return tree, nil
	}
	return TreeOf(func(args ...string) *exec.Cmd { return exec.Command("git", args...) }, "")
}

// TreeOf は、gitが返すコマンドの見る作業ツリーの、今の中身（commitしていない変更も含む）のtreeを作って返す。indexは変えない。temporaryは、一時ファイルを置くフォルダー。
func TreeOf(git func(args ...string) *exec.Cmd, temporary string) (string, error) {
	command := func(index string, args ...string) (string, error) {
		cmd := git(args...)
		if index != "" {
			cmd.Env = append(cmd.Environ(), "GIT_INDEX_FILE="+index)
		}
		cmd.Stderr = os.Stderr
		out, err := cmd.Output()
		return strings.TrimSpace(string(out)), err
	}
	index, err := command("", "rev-parse", "--path-format=absolute", "--git-path", "index")
	if err != nil {
		return "", err
	}
	copied, err := os.MkdirTemp(temporary, "scia-index-")
	if err != nil {
		return "", err
	}
	defer os.RemoveAll(copied)
	path := filepath.Join(copied, "index")
	if err := copyIndex(index, path); err != nil && !os.IsNotExist(err) {
		return "", err
	}
	if _, err = command(path, "add", "-A"); err != nil {
		return "", err
	}
	return command(path, "write-tree")
}

// copyIndex は、indexを更新日時も同じままtoにコピーする。gitは、indexと同じ秒か、あとに変わったファイルだけを、更新日時と長さが同じでも中身まで見る。コピーの更新日時が新しいと、gitがファイルを書いた直後の書き換えに気付かない。
func copyIndex(index, to string) error {
	from, err := os.Open(index)
	if err != nil {
		return err
	}
	defer from.Close()
	info, err := from.Stat()
	if err != nil {
		return err
	}
	data, err := io.ReadAll(from)
	if err != nil {
		return err
	}
	if err := os.WriteFile(to, data, 0600); err != nil {
		return err
	}
	return os.Chtimes(to, info.ModTime(), info.ModTime())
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
	derivedData := ""
	if len(args) == 4 && args[0] == "record" {
		args, derivedData = args[:3], args[3]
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
			route, _, err := remotejob.CurrentRoute()
			if err != nil {
				return err
			}
			if derivedData != "" && !route.HasApp(derivedData) {
				return fmt.Errorf("error: make %sの途中で、%sがあとに頼んだビルドのアプリに替わったので、通ったものとして記録しません。もう一度make %sを走らせてください", kind, remotejob.BuiltApp(derivedData), kind)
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
	return fmt.Errorf("使い方: Tools/run check-stamp tree | record <check|test> <tree> [<DerivedData>] | record-remote <check|test> <tree> | missing <commit>")
}
