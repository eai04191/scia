package buildsteps

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"scia.tools/internal/tool"
)

// 元のcheckoutには別のbranchや編集中のファイルがあるので、Tools/runもpushしたcommitから取り出す。
const pushAndPublish = `set -euo pipefail
head=$("$1" rev-parse --verify refs/heads/main)
"$1" push origin "$head:refs/heads/main"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
"$1" archive "$head" Tools Packages | tar -xf - -C "$dir"
"$dir/Tools/run" what-to-test publish "$head"
`

func ScheduledPush(args []string) error {
	if len(args) != 1 || (args[0] != "install" && args[0] != "uninstall") {
		fmt.Fprintln(os.Stderr, "使い方: Tools/run scheduled-push install|uninstall")
		return tool.ExitCode(64)
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	label := "net.mizle.scia.scheduled-push"
	plist := filepath.Join(home, "Library/LaunchAgents", label+".plist")
	log := filepath.Join(home, "Library/Logs/scia-scheduled-push.log")
	domain := fmt.Sprintf("gui/%d", os.Getuid())
	unload := func() error {
		if exec.Command("launchctl", "print", domain+"/"+label).Run() != nil {
			return nil
		}
		return tool.Run("launchctl", "bootout", domain+"/"+label)
	}
	if args[0] == "uninstall" {
		if err := unload(); err != nil {
			return err
		}
		if err := os.Remove(plist); err != nil && !os.IsNotExist(err) {
			return err
		}
		fmt.Println("自動pushを外しました")
		return nil
	}
	common, err := git("rev-parse", "--git-common-dir")
	if err != nil {
		return err
	}
	repo, err := filepath.Abs(filepath.Join(common, ".."))
	if err != nil {
		return err
	}
	repo, err = filepath.EvalSymlinks(repo)
	if err != nil {
		return err
	}
	gitPath, err := exec.LookPath("git")
	if err != nil {
		return err
	}
	lfs, err := exec.LookPath("git-lfs")
	if err != nil {
		return fmt.Errorf("git-lfsが見つかりません（pre-pushのhookが使う）")
	}
	paths := []string{filepath.Dir(lfs), "/usr/bin", "/bin"}
	for _, name := range []string{"go", "gh", "codex"} {
		path, err := exec.LookPath(name)
		if err != nil {
			return err
		}
		paths = append(paths, filepath.Dir(path))
	}
	for _, dir := range []string{filepath.Dir(plist), filepath.Dir(log)} {
		if err := os.MkdirAll(dir, 0755); err != nil {
			return err
		}
	}
	config := struct {
		Label                              string
		WorkingDirectory                   string
		ProgramArguments                   []string
		EnvironmentVariables               struct{ PATH string }
		StartCalendarInterval              struct{ Hour, Minute int }
		StandardOutPath, StandardErrorPath string
	}{
		Label:             label,
		WorkingDirectory:  repo,
		ProgramArguments:  []string{"/bin/bash", "-c", pushAndPublish, label, gitPath},
		StandardOutPath:   log,
		StandardErrorPath: log,
	}
	config.EnvironmentVariables.PATH = strings.Join(paths, ":")
	config.StartCalendarInterval.Hour = 4
	config.StartCalendarInterval.Minute = 50
	data, err := json.Marshal(config)
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(plist), ".scheduled-")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := tool.Run("plutil", "-convert", "xml1", tmp.Name()); err != nil {
		return err
	}
	if err := os.Rename(tmp.Name(), plist); err != nil {
		return err
	}
	if err := unload(); err != nil {
		return err
	}
	if err := tool.Run("launchctl", "bootstrap", domain, plist); err != nil {
		return err
	}
	fmt.Printf("毎朝4:50に%sのmainをpushします（ログ: %s）\n", repo, log)
	return nil
}
