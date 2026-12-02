package buildutil

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"scia.tools/internal/tool"
	"sort"
	"strconv"
	"strings"
	"time"
)

func Version(s string) []int {
	var v []int
	for _, p := range strings.Split(s, ".") {
		n, err := strconv.Atoi(p)
		if err == nil {
			v = append(v, n)
		}
	}
	return v
}
func Newer(a, b []int) bool {
	for i := 0; i < min(len(a), len(b)); i++ {
		if a[i] != b[i] {
			return a[i] > b[i]
		}
	}
	return len(a) > len(b)
}
func ReadPlist(path string, out any) error {
	data, err := tool.Output("plutil", "-convert", "json", "-o", "-", path)
	if err != nil {
		return err
	}
	return json.Unmarshal(data, out)
}
func CheckSymbols(args []string) error {
	path := "Packages/SciaCore/Sources/SciaCore/SymbolPalette/Resources/symbols.json"
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	var info struct {
		MacOS string `json:"macOS"`
	}
	if err = json.Unmarshal(data, &info); err != nil {
		return err
	}
	if runtime.GOOS != "darwin" {
		return nil
	}
	local, err := tool.Output("sw_vers", "-productVersion")
	if err != nil {
		return err
	}
	version := strings.TrimSpace(string(local))
	if Newer(Version(version), Version(info.MacOS)) {
		fmt.Printf("%s: warning: アイコンのデータはmacOS %sで作った。手元はmacOS %sなので、新しいアイコンを並べるならTools/run build-symbol-dataで作り直す\n", path, info.MacOS, version)
	}
	return nil
}

var tableEntry = regexp.MustCompile(`(?m)^\s*"(iPhone\d+,\d+)":`)
var flatSet = regexp.MustCompile(`static let flatIdentifiers: Set<String> = \[([^\]]*)\]`)
var identifier = regexp.MustCompile(`"(iPhone\d+,\d+)"`)

func KnownIdentifiers(source string) (map[string]bool, error) {
	known := map[string]bool{}
	for _, m := range tableEntry.FindAllStringSubmatch(source, -1) {
		known[m[1]] = true
	}
	flat := flatSet.FindStringSubmatch(source)
	if flat == nil {
		return nil, fmt.Errorf("flatIdentifiersが見つからない")
	}
	for _, m := range identifier.FindAllStringSubmatch(flat[1], -1) {
		known[m[1]] = true
	}
	if len(known) == 0 {
		return nil, fmt.Errorf("機種の表が見つからない")
	}
	return known, nil
}
func CheckCutouts(args []string) error {
	table := tool.Path("App/Sources/Notices/StatusBarTickerView.swift")
	source, err := os.ReadFile(table)
	if err != nil {
		return err
	}
	known, err := KnownIdentifiers(string(source))
	if err != nil {
		return fmt.Errorf("%s: %w", table, err)
	}
	project, err := os.ReadFile(tool.Path("project.yml"))
	if err != nil {
		return err
	}
	m := regexp.MustCompile(`(?m)^  deploymentTarget:\n    iOS: "([0-9.]+)"`).FindSubmatch(project)
	if m == nil {
		return fmt.Errorf("%s: iOSのdeploymentTargetが見つからない", tool.Path("project.yml"))
	}
	minimum := Version(string(m[1]))
	data, err := tool.Output("xcrun", "simctl", "list", "runtimes", "-j")
	if err != nil {
		return err
	}
	var list struct {
		Runtimes []struct {
			Platform, Version    string
			IsAvailable          *bool
			SupportedDeviceTypes []struct{ ProductFamily, Name, BundlePath string }
		}
	}
	if err = json.Unmarshal(data, &list); err != nil {
		return err
	}
	devices := map[string][]string{}
	for _, r := range list.Runtimes {
		if r.Platform != "iOS" || (r.IsAvailable != nil && !*r.IsAvailable) || Newer(minimum, Version(r.Version)) {
			continue
		}
		for _, d := range r.SupportedDeviceTypes {
			if d.ProductFamily != "iPhone" {
				continue
			}
			if _, ok := devices[d.Name]; ok {
				continue
			}
			var profile struct {
				ModelIdentifier             string
				RepresentedModelIdentifiers []string
			}
			if err := ReadPlist(filepath.Join(d.BundlePath, "Contents/Resources/profile.plist"), &profile); err != nil {
				return err
			}
			devices[d.Name] = append([]string{profile.ModelIdentifier}, profile.RepresentedModelIdentifiers...)
		}
	}
	if len(devices) == 0 {
		return fmt.Errorf("Sciaの最低対応OS以降のiOSのシミュレーターのランタイムが入っていない")
	}
	var names []string
	for n := range devices {
		names = append(names, n)
	}
	sort.Strings(names)
	missing := false
	for _, name := range names {
		ids := devices[name]
		found := false
		set := map[string]bool{}
		for _, id := range ids {
			set[id] = true
			// iPhone Duoはステータスバーが横に縦配置され、上端を流す通知の形が合わないため除外する。
			if known[id] || id == "iPhone19,4" {
				found = true
			}
		}
		if found {
			continue
		}
		ids = nil
		for id := range set {
			ids = append(ids, id)
		}
		sort.Strings(ids)
		missing = true
		fmt.Printf("%s: error: ステータスバーの通知の機種の表に%s（%s）がない。アイランドかノッチを測って表に足すか、切り欠きがなければflatIdentifiersに、表に入れないならTools/internal/buildutil/buildutil.goの除外条件に足す\n", table, name, strings.Join(ids, ", "))
	}
	if missing {
		return tool.ExitCode(1)
	}
	return nil
}

// 別ソースの警告のnoteがこのソースを指す場合、その.diaが再生成されるまで失敗する。
// 診断ごとの位置を読むには.diaのビットストリームの解析が必要なため、既存のパスによる検査を維持する。
func CheckWarnings(args []string) error {
	derived, arch, config := "DerivedData", "", "Debug"
	if len(args) > 0 {
		derived = args[0]
	}
	if len(args) > 1 {
		arch = args[1]
	} else {
		a, err := tool.Output("uname", "-m")
		if err != nil {
			return err
		}
		arch = strings.TrimSpace(string(a))
	}
	if len(args) > 2 {
		config = args[2]
	}
	objects := filepath.Join(derived, "Build/Intermediates.noindex/Scia.build", config+"-iphonesimulator/Scia.build/Objects-normal", arch)
	for _, p := range []string{objects, filepath.Join(objects, "Scia-OutputFileMap.json")} {
		if _, err := os.Stat(p); err != nil {
			return fmt.Errorf("error: %s がありません。先にビルドしてください", p)
		}
	}
	data, err := os.ReadFile(filepath.Join(objects, "Scia-OutputFileMap.json"))
	if err != nil {
		return err
	}
	var mapping map[string]struct {
		Diagnostics string `json:"diagnostics"`
	}
	if err = json.Unmarshal(data, &mapping); err != nil {
		return err
	}
	var sources []string
	for s := range mapping {
		sources = append(sources, s)
	}
	sort.Strings(sources)
	found := false
	for _, source := range sources {
		dia := mapping[source].Diagnostics
		if dia == "" {
			continue
		}
		if _, err := os.Stat(dia); os.IsNotExist(err) {
			continue
		} else if err != nil {
			return err
		}
		data, err := tool.Output("strings", "-n", "4", dia)
		if err != nil {
			return err
		}
		lines := strings.Split(strings.TrimSuffix(string(data), "\n"), "\n")
		own := false
		for _, line := range lines {
			if source == "" && strings.HasSuffix(line, ".swift") {
				source = line
				own = true
				break
			}
			if line == source {
				own = true
			}
		}
		if !own {
			continue
		}
		var details []string
		for _, line := range lines {
			if line == "DIAG" || strings.HasSuffix(line, ".swift") || line == "C8< " || strings.HasPrefix(line, "http://") || strings.HasPrefix(line, "https://") || strings.Contains(line, "@http://") || strings.Contains(line, "@https://") {
				continue
			}
			details = append(details, line)
		}
		found = true
		fmt.Fprintf(os.Stderr, "%s: error: Swiftの警告が残っています: %s\n", source, strings.ReplaceAll(strings.Join(details, "|"), "|", " / "))
	}
	if found {
		return tool.ExitCode(1)
	}
	return nil
}
func EmbedBuildInfo(args []string) error {
	branch, commit := os.Getenv("SCIA_GIT_BRANCH"), os.Getenv("SCIA_GIT_COMMIT")
	if branch != "" || commit != "" {
		if branch == "" || commit == "" {
			return fmt.Errorf("SCIA_GIT_BRANCHとSCIA_GIT_COMMITは両方渡してください")
		}
	} else {
		root := os.Getenv("SRCROOT")
		if root == "" {
			return fmt.Errorf("SRCROOTがありません")
		}
		cmd := exec.Command("git", "-C", root, "symbolic-ref", "--short", "-q", "HEAD")
		b, err := cmd.Output()
		branch = strings.TrimSpace(string(b))
		if err != nil {
			branch = "(detached HEAD)"
		}
		c, err := tool.Output("git", "-C", root, "rev-parse", "--short", "HEAD")
		if err != nil {
			return err
		}
		commit = strings.TrimSpace(string(c))
		status, err := tool.Output("git", "-C", root, "status", "--porcelain")
		if err != nil {
			return err
		}
		if len(bytes.TrimSpace(status)) > 0 {
			commit += "-dirty"
		}
	}
	dir, plist := os.Getenv("TARGET_BUILD_DIR"), os.Getenv("INFOPLIST_PATH")
	if dir == "" || plist == "" {
		return fmt.Errorf("TARGET_BUILD_DIRとINFOPLIST_PATHが必要です")
	}
	path := filepath.Join(dir, plist)
	for _, v := range [][2]string{{"SciaGitBranch", branch}, {"SciaGitCommit", commit}, {"SciaBuildDate", time.Now().UTC().Format("2006-01-02T15:04:05Z")}, {"SciaSettingsStorage", os.Getenv("SCIA_SETTINGS_STORAGE")}} {
		if err := tool.Run("plutil", "-replace", v[0], "-string", v[1], path); err != nil {
			return err
		}
	}
	return nil
}
func StripDebugScheme(args []string) error {
	for _, c := range strings.Fields(os.Getenv("SWIFT_ACTIVE_COMPILATION_CONDITIONS")) {
		if c == "DEBUG" {
			return nil
		}
	}
	dir, plist := os.Getenv("TARGET_BUILD_DIR"), os.Getenv("INFOPLIST_PATH")
	if dir == "" || plist == "" {
		return fmt.Errorf("TARGET_BUILD_DIRとINFOPLIST_PATHが必要です")
	}
	path := filepath.Join(dir, plist)
	if err := exec.Command("plutil", "-extract", "SciaDebugURLScheme", "raw", path).Run(); err != nil {
		return nil
	}
	var info struct {
		URLTypes []struct {
			Name string `json:"CFBundleURLName"`
		} `json:"CFBundleURLTypes"`
	}
	if err := ReadPlist(path, &info); err != nil {
		return err
	}
	for i, t := range info.URLTypes {
		if t.Name == "net.mizle.scia.debug" {
			return tool.Run("/usr/libexec/PlistBuddy", "-c", fmt.Sprintf("Delete :CFBundleURLTypes:%d", i), "-c", "Delete :SciaDebugURLScheme", path)
		}
	}
	return fmt.Errorf("error: Info.plistにnet.mizle.scia.debugのURLスキームがない")
}
