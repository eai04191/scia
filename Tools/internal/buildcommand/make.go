package buildcommand

import (
	"maps"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
)

// Place は、agentのシェルで打たれたmakeのターゲットを、どこで走らせるか。
type Place int

const (
	// コンパイルしない。そのままこのMacで走らせる
	Plain Place = iota
	// 別のMacで走らせる
	Remote
	// 別のMacで走らせる長い検証。Makefileが自分で入口を呼ぶ
	Dispatched
	// 署名、手元の端末、手元のビルドの結果が要るので、本物のswiftとxcodebuildでこのMacで走らせる
	Here
	// ほかのターゲットや入口が走らせるもの。直接は打たない
	Internal
)

// Goal は、Makefileのターゲットの扱い。
type Goal struct {
	Place Place
	// 走らせると書き出す、.gitignoreの対象のファイル。別のMacで走らせたら受け取る
	Output []string
	// Internalのターゲットの代わりに打つもの
	Instead string
}

// goals は、Sciaのターゲットのうち、コンパイルするもの。ここにないターゲットは、コンパイルしないものとして扱う。
var goals = map[string]Goal{
	"lint": {Place: Remote}, "test-lint": {Place: Remote},
	"setting-keys": {Place: Remote}, "proto": {Place: Remote}, "check-proto": {Place: Remote},
	"menu-editor": {Place: Remote, Output: []string{"DerivedData/menu-editor.html"}},
	"test-core":   {Place: Remote}, "test-memory-cache": {Place: Remote}, "test-release": {Place: Remote},

	"check": {Place: Dispatched}, "test": {Place: Dispatched}, "check-test": {Place: Dispatched},

	"build": {Place: Here}, "warnings": {Place: Here}, "strings": {Place: Here}, "check-strings": {Place: Here}, "index-lint": {Place: Here}, "build-release-strict": {Place: Here},
	"scenario-build": {Place: Here}, "scenario-setup": {Place: Here}, "scenario-reset": {Place: Here}, "scenario-run": {Place: Here},
	"promo": {Place: Here}, "readme-screenshots": {Place: Here}, "archive": {Place: Here}, "testflight": {Place: Here},

	"check-here": {Place: Internal, Instead: "check"}, "check-steps": {Place: Internal, Instead: "check"}, "check-test-here": {Place: Internal, Instead: "check-test"},
	"test-here": {Place: Internal, Instead: "test"}, "test-on-sim": {Place: Internal, Instead: "test"}, "test-core-here": {Place: Internal, Instead: "test-core"},
}

// GoalNamed は、ターゲットの扱いを返す。
func GoalNamed(name string) Goal {
	if logged, found := strings.CutPrefix(name, "logged-"); found {
		return Goal{Place: Internal, Instead: logged}
	}
	return goals[name]
}

// CompilingGoals は、コンパイルするターゲットの名前を返す。
func CompilingGoals() []string { return slices.Sorted(maps.Keys(goals)) }

// ToolCompiles は、Tools/runの呼び出しが、中でswiftかxcodebuildにコンパイルさせるかを返す。
func ToolCompiles(args []string) bool {
	return len(args) > 0 && slices.Contains([]string{"scia-lint-tool", "proto", "system-ui-check", "promo-record", "readme-screenshots"}, args[0])
}

// Make は、makeの呼び出し。
type Make struct {
	// -Cで渡された場所
	Directory string
	Options   []string
	Variables []string
	Goals     []string
	// 何も走らせない呼び出しか、ほかのMakefileを使う呼び出し
	other bool
}

var (
	makeVariable = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_.-]*[:+?]?=`)
	// -kC <場所>のように、値を次の引数で受け取るオプションを、ほかのオプションとまとめたもの
	bundledOptions = regexp.MustCompile(`^(-[bmBdeikLnpqrRsSwhtv]+)([Cf])$`)
)

// ParseMake は、makeの引数を読む。
func ParseMake(args []string) Make {
	var m Make
	for i := 0; i < len(args); i++ {
		arg := args[i]
		value := func() string {
			if i+1 < len(args) {
				i++
				return args[i]
			}
			return ""
		}
		if parts := bundledOptions.FindStringSubmatch(arg); parts != nil {
			m.addShort(parts[1])
			arg = "-" + parts[2]
		}
		switch {
		case arg == "-C" || arg == "--directory":
			m.Directory = filepath.Join(m.Directory, value())
		case strings.HasPrefix(arg, "-C"):
			m.Directory = filepath.Join(m.Directory, arg[2:])
		case strings.HasPrefix(arg, "--directory="):
			m.Directory = filepath.Join(m.Directory, strings.TrimPrefix(arg, "--directory="))
		case slices.Contains([]string{"-f", "--file", "--makefile"}, arg):
			m.useFile(value())
		case strings.HasPrefix(arg, "-f"):
			m.useFile(arg[2:])
		case strings.HasPrefix(arg, "--file="), strings.HasPrefix(arg, "--makefile="):
			m.useFile(arg[strings.Index(arg, "=")+1:])
		case slices.Contains([]string{"-o", "-W", "-I", "-l", "--old-file", "--what-if", "--include-dir"}, arg):
			m.Options = append(m.Options, arg, value())
		case (arg == "-j" || arg == "--jobs") && i+1 < len(args) && strings.Trim(args[i+1], "0123456789") == "":
			m.Options = append(m.Options, "-j"+value())
		case strings.HasPrefix(arg, "--"):
			m.other = m.other || slices.Contains([]string{"--dry-run", "--just-print", "--recon", "--question", "--touch", "--version", "--help"}, arg)
			m.Options = append(m.Options, arg)
		case strings.HasPrefix(arg, "-") && len(arg) > 1:
			m.addShort(arg)
		case makeVariable.MatchString(arg):
			m.Variables = append(m.Variables, arg)
		default:
			m.Goals = append(m.Goals, arg)
		}
	}
	return m
}

// addShort は、1文字のオプションをまとめたものを足す。
func (m *Make) addShort(options string) {
	m.other = m.other || strings.ContainsAny(options, "nqtvh")
	m.Options = append(m.Options, options)
}

// useFile は、-fで渡されたMakefileを読む呼び出しにする。Sciaのものを名前で渡しただけなら、渡さない呼び出しと同じに扱う。
func (m *Make) useFile(path string) {
	m.other = m.other || filepath.Base(path) != "Makefile"
	m.Options = append(m.Options, "-f", path)
}

// Value は、変数の値を返す。引数になければ環境変数を見る。makeも同じ順で決める。
func (m Make) Value(name string) string {
	for _, variable := range slices.Backward(m.Variables) {
		if value, found := strings.CutPrefix(variable, name+"="); found {
			return value
		}
	}
	return os.Getenv(name)
}

// Arguments は、同じ場所で呼び直すときに渡す引数を返す。
func (m Make) Arguments() []string { return slices.Concat(m.Options, m.Variables, m.Goals) }

// Place は、並んだターゲットのうち最初のものを、どこで走らせるかを返す。
func (m Make) Place() Place {
	if len(m.Goals) == 0 {
		return Plain
	}
	return GoalNamed(m.Goals[0]).Place
}

// Internal は、直接は打たないターゲットがあれば、その名前と、代わりに打つターゲットを返す。
func (m Make) Internal() (name, instead string) {
	for _, name := range m.Goals {
		if goal := GoalNamed(name); goal.Place == Internal {
			return name, goal.Instead
		}
	}
	return "", ""
}

// Parts は、続けて同じ場所で走らせるターゲットごとに分けて返す。
func (m Make) Parts() []Make {
	var parts []Make
	for _, name := range m.Goals {
		if last := len(parts) - 1; last >= 0 && parts[last].Place() == GoalNamed(name).Place && parts[last].Place() != Dispatched {
			parts[last].Goals = append(parts[last].Goals, name)
			continue
		}
		part := m
		part.Goals = []string{name}
		parts = append(parts, part)
	}
	return parts
}

// Places は、directoryで呼ぶと走る、Sciaのターゲットの扱いを返す。Sciaの外での呼び出しと、何も走らせない呼び出しでは空を返す。
func (m Make) Places(directory string) []Place {
	if filepath.IsAbs(m.Directory) {
		directory = m.Directory
	} else {
		directory = filepath.Join(directory, m.Directory)
	}
	if m.other || !IsScia(directory) {
		return nil
	}
	var places []Place
	for _, name := range m.Goals {
		places = append(places, GoalNamed(name).Place)
	}
	return places
}

// IsScia は、dirがSciaのリポジトリか、その複製のいちばん上かを返す。
func IsScia(dir string) bool {
	for _, name := range []string{"project.yml", "Packages/SciaCore/Package.swift"} {
		if _, err := os.Stat(filepath.Join(dir, name)); err != nil {
			return false
		}
	}
	return true
}
