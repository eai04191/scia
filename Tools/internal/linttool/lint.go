package linttool

import (
	"context"
	"crypto/sha256"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"sort"
	"strings"
	"time"
)

func key() (string, error) {
	tree, err := tool.Output("Tools/run", "check-stamp", "tree")
	if err != nil {
		return "", err
	}
	folder, err := tool.Output("git", "rev-parse", strings.TrimSpace(string(tree))+":Tools/SciaLint")
	if err != nil {
		return "", err
	}
	version, err := exec.Command("swift", "--version").Output()
	if err != nil {
		return "", err
	}
	data := strings.TrimSpace(string(folder)) + "\n" + strings.TrimSpace(string(version)) + "\n"
	return fmt.Sprintf("%x", sha256.Sum256([]byte(data)))[:16], nil
}
func binaries(common, started string) (string, error) {
	dir := filepath.Join(common, "bin", started)
	if err := os.MkdirAll(filepath.Join(common, "bin"), 0755); err != nil {
		return "", err
	}
	lock, err := tool.Lock(context.Background(), filepath.Join(common, "bin.lock"), -1)
	if err != nil {
		return "", err
	}
	if info, err := os.Stat(dir); err == nil && info.IsDir() {
		err = os.Chtimes(dir, time.Now(), time.Now())
		lock.Close()
		return dir, err
	} else if err != nil && !os.IsNotExist(err) {
		lock.Close()
		return "", err
	}
	lock.Close()
	fmt.Fprintln(os.Stderr, "Tools/SciaLintの中身かSwiftの版が変わったので、SciaLintをReleaseでビルドします")
	cmd := exec.Command("swift", "build", "--package-path", "Tools/SciaLint", "-c", "release", "--quiet")
	cmd.Stdout = os.Stderr
	cmd.Stderr = os.Stderr
	err = tool.Wait(cmd)
	// 並べて走らせるSciaLintのテストを待つとき、swiftは待っていることを改行なしで出す。続けて出す違反の場所が、その行の途中から始まってしまう。
	fmt.Fprintln(os.Stderr)
	if err != nil {
		return "", err
	}
	current, err := key()
	if err != nil {
		return "", err
	}
	if current != started {
		return "", fmt.Errorf("error: ビルドの途中でTools/SciaLintが変わりました。もう一度走らせてください")
	}
	tmp, err := os.MkdirTemp(filepath.Join(common, "bin"), "tmp.")
	if err != nil {
		return "", err
	}
	defer os.RemoveAll(tmp)
	if err := tool.Run("cp", "Tools/SciaLint/.build/release/scia-lint", "Tools/SciaLint/.build/release/scia-index-lint", tmp+"/"); err != nil {
		return "", err
	}
	lock, err = tool.Lock(context.Background(), filepath.Join(common, "bin.lock"), -1)
	if err != nil {
		return "", err
	}
	defer lock.Close()
	if _, err := os.Stat(dir); os.IsNotExist(err) {
		if err := os.Rename(tmp, dir); err != nil {
			return "", err
		}
	} else if err != nil {
		return "", err
	}
	if err := os.Chtimes(dir, time.Now(), time.Now()); err != nil {
		return "", err
	}
	entries, err := os.ReadDir(filepath.Join(common, "bin"))
	if err != nil {
		return "", err
	}
	type cached struct {
		name     string
		modified time.Time
	}
	var old []cached
	for _, e := range entries {
		if e.IsDir() && !strings.HasPrefix(e.Name(), "tmp.") {
			info, err := e.Info()
			if err != nil {
				return "", err
			}
			old = append(old, cached{e.Name(), info.ModTime()})
		}
	}
	sort.Slice(old, func(i, j int) bool { return old[i].modified.After(old[j].modified) })
	for _, e := range old[min(5, len(old)):] {
		if err := os.RemoveAll(filepath.Join(common, "bin", e.name)); err != nil {
			return "", err
		}
	}
	return dir, nil
}
func Run(args []string) error {
	if len(args) == 0 || (args[0] != "test" && (args[0] != "run" || len(args) < 2)) {
		return fmt.Errorf("使い方: Tools/run scia-lint-tool run <scia-lint|scia-index-lint> <引数>... | test")
	}
	data, err := tool.Output("git", "rev-parse", "--path-format=absolute", "--git-common-dir")
	if err != nil {
		return err
	}
	common := filepath.Join(strings.TrimSpace(string(data)), "scia-lint")
	started, err := key()
	if err != nil {
		return err
	}
	if args[0] == "run" {
		if args[1] != "scia-lint" && args[1] != "scia-index-lint" {
			return fmt.Errorf("unknown lint executable: %s", args[1])
		}
		dir, err := binaries(common, started)
		if err != nil {
			return err
		}
		return tool.Exec(filepath.Join(dir, args[1]), args[2:]...)
	}
	stamp := filepath.Join(common, "tested", started)
	if _, err := os.Stat(stamp); err == nil {
		fmt.Println("Tools/SciaLintの中身とSwiftの版が前に規則のテストを通したときと同じなので、飛ばします")
		return nil
	} else if !os.IsNotExist(err) {
		return err
	}
	if err := tool.Run("swift", "test", "--package-path", "Tools/SciaLint", "--quiet"); err != nil {
		return err
	}
	current, err := key()
	if err != nil {
		return err
	}
	if current != started {
		return nil
	}
	if err := os.MkdirAll(filepath.Dir(stamp), 0755); err != nil {
		return err
	}
	return os.WriteFile(stamp, nil, 0644)
}
