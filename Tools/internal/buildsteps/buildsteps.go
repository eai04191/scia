package buildsteps

import (
	"crypto/sha256"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"scia.tools/internal/sim"
	"scia.tools/internal/tool"
	"sort"
	"strings"
)

func git(args ...string) (string, error) {
	data, err := tool.Output("git", args...)
	return strings.TrimSpace(string(data)), err
}
func TestflightGuard(args []string) error {
	main, err := git("rev-parse", "--verify", "--quiet", "refs/heads/main")
	if err != nil {
		return fmt.Errorf("error: ローカルのmainがないので、TestFlightに出せません")
	}
	head, err := git("rev-parse", "HEAD")
	if err != nil {
		return err
	}
	if head != main {
		return fmt.Errorf("error: TestFlightにはmainの先端だけを出します。HEADがmainの先端ではありません")
	}
	dirty, err := git("status", "--porcelain")
	if err != nil {
		return err
	}
	if dirty != "" {
		return fmt.Errorf("error: TestFlightにはcommitした中身だけを出します。作業ツリーに変更があります")
	}
	return nil
}
func KeepCheckedApp(args []string) error {
	if len(args) != 2 {
		return fmt.Errorf("使い方: Tools/run keep-checked-app <tree> <DerivedData>")
	}
	tree, derived := args[0], args[1]
	app := filepath.Join(derived, "Build/Products/Debug-iphonesimulator/Scia.app")
	if info, err := os.Stat(app); err != nil || !info.IsDir() {
		return fmt.Errorf("error: %s がありません", app)
	}
	checked := filepath.Join(derived, "checked")
	if err := os.RemoveAll(checked); err != nil {
		return err
	}
	if err := os.MkdirAll(checked, 0755); err != nil {
		return err
	}
	if err := tool.Run("cp", "-Rc", app, checked+"/"); err != nil {
		return err
	}
	if err := os.WriteFile(filepath.Join(checked, "tree"), []byte(tree+"\n"), 0644); err != nil {
		return err
	}
	absolute, err := filepath.Abs(checked)
	if err != nil {
		return err
	}
	fmt.Printf("確かめた中身のアプリは%sに置きました\n", filepath.Join(absolute, "Scia.app"))
	return nil
}
func ContentHash(paths []string) (string, error) {
	var files []string
	for _, path := range paths {
		if err := filepath.WalkDir(path, func(path string, e fs.DirEntry, err error) error {
			if err != nil {
				return err
			}
			if e.Type().IsRegular() {
				files = append(files, path)
			}
			return nil
		}); err != nil {
			return "", err
		}
	}
	sort.Strings(files)
	hash := sha256.New()
	for _, path := range files {
		data, err := os.ReadFile(path)
		if err != nil {
			return "", err
		}
		fmt.Fprintf(hash, "%x  %s\n", sha256.Sum256(data), path)
	}
	return fmt.Sprintf("%x", hash.Sum(nil)), nil
}
func SystemUICheck(args []string) error {
	if len(args) < 2 {
		return fmt.Errorf("使い方: Tools/run system-ui-check <端末の名前> <DerivedDataのパス> <コンパイルキャッシュの引数>...")
	}
	device, derived := args[0], args[1]
	data, err := tool.Output("xcrun", "simctl", "getenv", device, "SIMULATOR_RUNTIME_BUILD_VERSION")
	if err != nil {
		return err
	}
	build := strings.TrimSpace(string(data))
	data, err = tool.Output("xcrun", "simctl", "getenv", device, "SIMULATOR_RUNTIME_VERSION")
	if err != nil {
		return err
	}
	version := strings.TrimSpace(string(data))
	common, err := git("rev-parse", "--git-common-dir")
	if err != nil {
		return err
	}
	hash, err := ContentHash([]string{"App/Sources/Navigation/ContextMenuPositioner.swift", "App/Sources/Navigation/TabArrangement.swift", "AppSystemUITests", "Tools/run", "Tools/internal/buildsteps"})
	if err != nil {
		return err
	}
	dir := filepath.Join(common, "scia-check/system-ui")
	stamp := filepath.Join(dir, build+"-"+hash[:16])
	if _, err := os.Stat(stamp); err == nil {
		return nil
	} else if !os.IsNotExist(err) {
		return err
	}
	fmt.Printf("シミュレーターのiOS %s（%s）と今のコードでは、まだSciaSystemUITestsを通していないので走らせます\n", version, build)
	destination, err := sim.Destination(device)
	if err != nil {
		return err
	}
	command := append([]string{"-project", "Scia.xcodeproj", "-scheme", "SciaSystemUITests", "-destination", destination, "-derivedDataPath", derived}, args[2:]...)
	command = append(command, "-collect-test-diagnostics", "never", "test")
	if err := tool.Run("xcodebuild", command...); err != nil {
		return err
	}
	if err := os.MkdirAll(dir, 0755); err != nil {
		return err
	}
	return os.WriteFile(stamp, nil, 0644)
}
func LLDB(args []string) error {
	root := tool.Root()
	mapping := "/^wt " + lldbQuote(root)
	packages, err := filepath.Glob(filepath.Join(root, "Packages", "*"))
	if err != nil {
		return err
	}
	for _, p := range packages {
		info, err := os.Stat(p)
		if err != nil {
			return err
		}
		if info.IsDir() {
			mapping += " /^src " + lldbQuote(p)
		}
	}
	return tool.Exec("xcrun", append([]string{"lldb", "-O", "settings set target.source-map " + mapping}, args...)...)
}
func lldbQuote(value string) string {
	return `"` + strings.NewReplacer(`\`, `\\`, `"`, `\"`).Replace(value) + `"`
}
