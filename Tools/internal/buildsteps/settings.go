package buildsteps

import (
	"bytes"
	"crypto/sha256"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/settingscompat"
	"scia.tools/internal/tool"
	"strconv"
	"strings"
)

const protoPath = "Packages/SciaCore/Proto"
const keysPath = "Packages/SciaCore/Tests/SciaCoreTests/Fixtures/setting-keys.json"

func rootGit(args ...string) (string, error) {
	return git(append([]string{"-C", tool.Root()}, args...)...)
}
func extract(commit, path, destination string) error {
	data, err := tool.Output("git", "-C", tool.Root(), "archive", commit, path)
	if err != nil {
		return err
	}
	cmd := exec.Command("tar", "-x", "-C", destination)
	cmd.Stdin = bytes.NewReader(data)
	cmd.Stderr = os.Stderr
	return tool.Wait(cmd)
}
func hasKeys(commit string) bool {
	return exec.Command("git", "-C", tool.Root(), "cat-file", "-e", commit+":"+keysPath).Run() == nil
}
func CompareSettingsMain(args []string) error {
	main, err := rootGit("rev-parse", "--verify", "--quiet", "refs/heads/main")
	if err != nil {
		return fmt.Errorf("error: ローカルのmainがないので、設定の保存の形を比べられません")
	}
	if err := exec.Command("git", "-C", tool.Root(), "cat-file", "-e", main+":"+protoPath).Run(); err != nil {
		return nil
	}
	tmp, err := os.MkdirTemp("", "scia-settings-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	if err := extract(main, protoPath, tmp); err != nil {
		return err
	}
	if hasKeys(main) {
		if err := extract(main, keysPath, tmp); err != nil {
			return err
		}
	}
	if err := tool.Run(tool.Path("Tools/run"), "buf", "breaking", tool.Path(protoPath), "--against", filepath.Join(tmp, protoPath)); err != nil {
		return err
	}
	return settingscompat.Run([]string{filepath.Join(tmp, protoPath), tool.Path(protoPath), filepath.Join(tmp, keysPath), tool.Path(keysPath)})
}
func shape(commit string) string {
	proto, _ := rootGit("rev-parse", "--verify", "--quiet", commit+":"+protoPath)
	keys, _ := rootGit("rev-parse", "--verify", "--quiet", commit+":"+keysPath)
	return proto + " " + keys
}
func SettingsStorageID(args []string) error {
	if len(args) != 2 {
		return fmt.Errorf("使い方: Tools/run settings-storage-id <commit> <branch>")
	}
	commit, branch := args[0], args[1]
	main, err := rootGit("rev-parse", "--verify", "--quiet", "refs/heads/main")
	if err != nil {
		return fmt.Errorf("error: ローカルのmainがないので、設定の保存先を決められません")
	}
	if shape(commit) == shape(main) {
		return nil
	}
	common, err := rootGit("rev-parse", "--path-format=absolute", "--git-common-dir")
	if err != nil {
		return err
	}
	hash := fmt.Sprintf("%x", sha256.Sum256([]byte(branch)))[:16]
	record := filepath.Join(common, "scia-settings-storage", hash)
	if err := os.MkdirAll(record, 0755); err != nil {
		return err
	}
	generation := 1
	data, err := os.ReadFile(filepath.Join(record, "generation"))
	if err == nil {
		generation, err = strconv.Atoi(strings.TrimSpace(string(data)))
	}
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	tmp, err := os.MkdirTemp("", "scia-settings-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	if err := extract(commit, protoPath, tmp); err != nil {
		return err
	}
	if hasKeys(commit) {
		if err := extract(commit, keysPath, tmp); err != nil {
			return err
		}
	}
	if info, err := os.Stat(filepath.Join(record, "proto")); err == nil && info.IsDir() {
		cmd := exec.Command(tool.Path("Tools/run"), "buf", "breaking", filepath.Join(tmp, protoPath), "--against", filepath.Join(record, "proto"))
		cmd.Stdout = os.Stderr
		cmd.Stderr = os.Stderr
		err = tool.Wait(cmd)
		if err == nil {
			cmd = exec.Command(tool.Path("Tools/run"), "check-settings-compat", filepath.Join(record, "proto"), filepath.Join(tmp, protoPath), filepath.Join(record, "setting-keys.json"), filepath.Join(tmp, keysPath))
			cmd.Stdout = os.Stderr
			cmd.Stderr = os.Stderr
			err = tool.Wait(cmd)
		}
		if err != nil {
			generation++
			fmt.Fprintln(os.Stderr, "branchの中で設定の保存の形の互換を壊したので、このbranchの設定を共有の保存先からコピーし直します")
		}
	} else if err != nil && !os.IsNotExist(err) {
		return err
	}
	if err := os.RemoveAll(filepath.Join(record, "proto")); err != nil {
		return err
	}
	if err := tool.Run("mv", filepath.Join(tmp, protoPath), filepath.Join(record, "proto")); err != nil {
		return err
	}
	if err := os.Remove(filepath.Join(record, "setting-keys.json")); err != nil && !os.IsNotExist(err) {
		return err
	}
	if _, err := os.Stat(filepath.Join(tmp, keysPath)); err == nil {
		if err := tool.Run("mv", filepath.Join(tmp, keysPath), filepath.Join(record, "setting-keys.json")); err != nil {
			return err
		}
	} else if !os.IsNotExist(err) {
		return err
	}
	if err := os.WriteFile(filepath.Join(record, "generation"), []byte(fmt.Sprintln(generation)), 0644); err != nil {
		return err
	}
	fmt.Printf("%s#%d\n", branch, generation)
	return nil
}
