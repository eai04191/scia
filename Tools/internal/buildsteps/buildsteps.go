package buildsteps

import (
	"context"
	"crypto/sha256"
	"fmt"
	"os"
	"path/filepath"
	"scia.tools/internal/checkstamp"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/sim"
	"scia.tools/internal/tool"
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
	app := remotejob.BuiltApp(derived)
	if info, err := os.Stat(app); err != nil || !info.IsDir() {
		return fmt.Errorf("error: %s がありません", app)
	}
	checked := filepath.Join(derived, "checked")
	route, _, err := remotejob.CurrentRoute()
	if err != nil {
		return err
	}
	if route.Contents == nil {
		return keepApp(tree, app, checked)
	}
	lock, err := remotejob.LockProducts(context.Background(), derived, os.Stderr)
	if err != nil {
		return err
	}
	defer lock.Close()
	if !route.HasApp(derived) {
		fmt.Printf("%sはあとに頼んだビルドのアプリに替わっているので、確かめた中身のアプリとしては置きません\n", app)
		return nil
	}
	requested := route.Contents.Requested
	if info, err := os.Stat(checked); err == nil && info.ModTime().After(requested) {
		fmt.Printf("%sにはあとに頼んだ検証のアプリがあるので、置き換えません\n", checked)
		return nil
	}
	if err := keepApp(tree, app, checked); err != nil {
		return err
	}
	return os.Chtimes(checked, requested, requested)
}

// keepApp は、treeを確かめたアプリをcheckedに置く。
func keepApp(tree, app, checked string) error {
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

// contentHash は、確かめている中身のうち、pathsの下のファイルのハッシュを返す。
func contentHash(paths ...string) (string, error) {
	tree, err := checkstamp.Tree()
	if err != nil {
		return "", err
	}
	listing, err := git(append([]string{"ls-tree", "-r", tree, "--"}, paths...)...)
	return fmt.Sprintf("%x", sha256.Sum256([]byte(listing))), err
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
	hash, err := contentHash("App/Sources/Navigation/ContextMenuPositioner.swift", "App/Sources/Navigation/TabArrangement.swift", "AppSystemUITests", "Tools/run", "Tools/internal/buildsteps")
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
