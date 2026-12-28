package buildcommand

import (
	"maps"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/shelltext"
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
	// 手元の端末を使う。コンパイルだけを別のMacで済ませ、残りをこのMacで走らせる
	Routed
	// 手元にしかない証明書で署名するので、本物のxcodebuildでこのMacで走らせる
	Here
	// ほかのターゲットや入口が走らせるもの。直接は打たない
	Internal
)

// Goal は、Makefileのターゲットの扱い。
type Goal struct {
	Place Place
	// 走らせると書き出す、.gitignoreの対象のファイル。別のMacで走らせたら受け取る
	Output []string
	// ビルドの結果。別のMacで走らせたら受け取る
	Products []string
	// 先に走らせたビルドの結果を読む。別のMacに残っているのはほかの依頼のビルドかもしれないので、同じ依頼の中でビルドする
	ReadsBuild bool
	// ビルドの結果のうち、インデックスを読む。コンパイルキャッシュから戻したファイルのものは、前の中身のまま残る
	ReadsIndex bool
	// Internalのターゲットの代わりに打つもの
	Instead string
}

// DerivedDataは、変数DERIVED_DATAで変えられる。
const derivedData = "DerivedData"

var app = []string{derivedData + "/Build/Products/Debug-iphonesimulator/Scia.app"}

// goals は、Sciaのターゲットのうち、コンパイルするもの。ここにないターゲットの扱いは、Discoverが決める。
var goals = map[string]Goal{
	"lint": {Place: Remote}, "test-lint": {Place: Remote},
	"setting-keys": {Place: Remote}, "proto": {Place: Remote}, "check-proto": {Place: Remote},
	"menu-editor": {Place: Remote, Output: []string{derivedData + "/menu-editor.html"}},
	"test-core":   {Place: Remote}, "test-memory-cache": {Place: Remote}, "test-release": {Place: Remote},

	"check": {Place: Dispatched}, "test": {Place: Dispatched}, "check-test": {Place: Dispatched},

	"build": {Place: Remote, Products: app}, "warnings": {Place: Remote, Products: app}, "strings": {Place: Remote, Products: app},
	"check-strings": {Place: Remote, Products: app, ReadsBuild: true}, "index-lint": {Place: Remote, Products: app, ReadsBuild: true, ReadsIndex: true},
	"build-release-strict": {Place: Remote, Products: []string{derivedData + "/release-strict/Build/Products/Release-iphonesimulator/Scia.app"}},

	"scenario-build": {Place: Routed}, "scenario-setup": {Place: Routed}, "scenario-reset": {Place: Routed}, "scenario-run": {Place: Routed},
	"promo": {Place: Routed}, "readme-screenshots": {Place: Routed},

	"archive": {Place: Here}, "testflight": {Place: Here},

	"check-here": {Place: Internal, Instead: "check", ReadsIndex: true}, "check-steps": {Place: Internal, Instead: "check", ReadsIndex: true}, "check-test-here": {Place: Internal, Instead: "check-test", ReadsIndex: true},
	"test-here":   {Place: Internal, Instead: "test", Output: []string{derivedData + "/Logs/Test/*.xcresult"}, Products: app},
	"test-on-sim": {Place: Internal, Instead: "test"}, "test-core-here": {Place: Internal, Instead: "test-core"},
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

// 手元の端末を使うTools/runのコマンドと、代わりに打つmakeのターゲット
var deviceTools = map[string]string{"system-ui-check": "test", "promo-record": "promo", "readme-screenshots": "readme-screenshots"}

// Tool は、Tools/runの呼び出しが、中でswiftかxcodebuildにコンパイルさせるかを返す。手元の端末を使うものでは、代わりに打つmakeのターゲットも返す。
func Tool(args []string) (compiles bool, target string) {
	if len(args) == 0 {
		return false, ""
	}
	target, found := deviceTools[args[0]]
	return found || args[0] == "scia-lint-tool" || args[0] == "proto", target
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
	// 表にないターゲットのうち、走らせるとコンパイルするもの
	discovered map[string]Place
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

// NoShell は、Makefileに書かれたコマンドを1つも走らせないための、makeの引数。--dry-runだけでは、+の付いた行、$(MAKE)を使う行、$(shell …)が走る。
const NoShell = "SHELL=/usr/bin/true"

// Discover は、表にないターゲットをどこで走らせるかを、directoryのMakefileで走るコマンドから決めて返す。ほかのbranchで足したばかりのターゲットは、まだ表にない。
func (m Make) Discover(directory string) Make {
	m.discovered = map[string]Place{}
	for _, name := range m.Goals {
		if _, listed := goals[name]; !listed && GoalNamed(name).Place == Plain {
			m.discovered[name] = m.placeOfCommands(directory, name, nil)
		}
	}
	return m
}

// placeOfCommands は、ターゲットnameが走らせるコマンドから、どこで走らせるかを返す。callersは、これを走らせるターゲットの、Makefileの場所と名前。
func (m Make) placeOfCommands(directory, name string, callers []string) Place {
	root := m.Root(directory)
	self := filepath.Join(root, name)
	if slices.Contains(callers, self) {
		return Plain
	}
	cmd := exec.Command("make", slices.Concat([]string{"--dry-run"}, m.Options, m.Variables, []string{NoShell, name})...)
	cmd.Dir = root
	out, err := cmd.Output()
	if err != nil {
		// 理由は、走らせたときにmakeが出す。
		return Plain
	}
	place := Plain
	for _, c := range shelltext.Commands(string(out), root) {
		switch placeOfCommand(c, slices.Concat(callers, []string{self})) {
		case Remote:
			return Remote
		case Routed:
			place = Routed
		}
	}
	return place
}

func placeOfCommand(c shelltext.Command, callers []string) Place {
	name, args := Resolve(c.Name(), c.Words[1:])
	if name == "make" {
		nested := ParseMake(args)
		for _, goal := range nested.Goals {
			place := GoalNamed(goal).Place
			if place == Plain || place == Internal {
				// 中で呼ばれるmakeが走らせるコマンドは、出力にない。
				place = nested.placeOfCommands(c.Directory, goal, callers)
			}
			if place == Remote || place == Routed {
				return place
			}
		}
	}
	compiles, target := MayCompile(name, args), ""
	if strings.HasSuffix(c.Words[0], "Tools/run") {
		compiles, target = Tool(args)
	}
	switch {
	case !compiles:
		return Plain
	case name == "xcodebuild" || target != "":
		return Routed
	}
	return Remote
}

// Goal は、ターゲットの扱いを返す。
func (m Make) Goal(name string) Goal {
	if place := m.discovered[name]; place != Plain {
		return Goal{Place: place}
	}
	return GoalNamed(name)
}

// Discovered は、表にないのに走らせるとコンパイルするターゲットを返す。
func (m Make) Discovered() []string {
	return slices.DeleteFunc(slices.Clone(m.Goals), func(name string) bool { return m.discovered[name] == Plain })
}

// Arguments は、同じ場所で呼び直すときに渡す引数を返す。
func (m Make) Arguments() []string { return slices.Concat(m.Options, m.Variables, m.Goals) }

// NeedsDevice は、端末か署名が要り、別のMacの端末のない枠では走らせられないターゲットがあれば、その名前を返す。
func (m Make) NeedsDevice() string {
	for _, name := range m.Goals {
		if place := GoalNamed(name).Place; place == Routed || place == Here || name == "test" || name == "check-test" {
			return name
		}
	}
	return ""
}

// Rebuilt は、前の依頼のビルドの結果を読むターゲットの前に、ビルドを足して返す。
func (m Make) Rebuilt() Make {
	reads := slices.IndexFunc(m.Goals, func(name string) bool { return GoalNamed(name).ReadsBuild })
	if reads < 0 {
		return m
	}
	if !slices.ContainsFunc(m.Goals[:reads], func(name string) bool { return slices.Contains([]string{"build", "warnings", "strings"}, name) }) {
		m.Goals = slices.Insert(slices.Clone(m.Goals), reads, "build")
	}
	// 並べて走らせると、ビルドを待たずに読む。
	m.Options = slices.DeleteFunc(slices.Clone(m.Options), func(option string) bool {
		return strings.HasPrefix(option, "-j") || strings.HasPrefix(option, "--jobs")
	})
	return m
}

// ReadsIndex は、ビルドが書いたインデックスを読むターゲットがあるかを返す。
func (m Make) ReadsIndex() bool {
	return slices.ContainsFunc(m.Goals, func(name string) bool { return GoalNamed(name).ReadsIndex })
}

// Files は、走らせると書き出すファイルと、ビルドの結果のパスを返す。
func (m Make) Files() (output, products []string) {
	directory := m.Value("DERIVED_DATA")
	if directory == "" {
		directory = derivedData
	}
	located := func(paths []string) []string {
		var moved []string
		for _, path := range paths {
			moved = append(moved, filepath.Join(directory, strings.TrimPrefix(path, derivedData)))
		}
		return moved
	}
	for _, name := range m.Goals {
		goal := GoalNamed(name)
		output = append(output, located(goal.Output)...)
		for _, path := range located(goal.Products) {
			if !slices.Contains(products, path) {
				products = append(products, path)
			}
		}
	}
	return output, products
}

// Place は、並んだターゲットのうち最初のものを、どこで走らせるかを返す。
func (m Make) Place() Place {
	if len(m.Goals) == 0 {
		return Plain
	}
	return m.Goal(m.Goals[0]).Place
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
		if last := len(parts) - 1; last >= 0 && parts[last].Place() == m.Goal(name).Place && parts[last].Place() != Dispatched {
			parts[last].Goals = append(parts[last].Goals, name)
			continue
		}
		part := m
		part.Goals = []string{name}
		parts = append(parts, part)
	}
	return parts
}

// Root は、directoryで呼んだときに、Makefileを読む場所を返す。
func (m Make) Root(directory string) string {
	if filepath.IsAbs(m.Directory) {
		return m.Directory
	}
	return filepath.Join(directory, m.Directory)
}

// Routes は、directoryで呼ぶと走るもののうち、コンパイルするSciaのターゲットの名前を返す。Sciaの外での呼び出しと、何も走らせない呼び出しでは空を返す。
func (m Make) Routes(directory string) []string {
	if m.other || !IsScia(m.Root(directory)) {
		return nil
	}
	m = m.Discover(directory)
	return slices.DeleteFunc(slices.Clone(m.Goals), func(name string) bool { return m.Goal(name).Place == Plain })
}

// HasGoal は、directoryのMakefileに、ターゲットnameがあるかを返す。Makefileを読めなければ、makeに理由を出させるために真を返す。
func HasGoal(directory, name string) bool {
	data, err := os.ReadFile(filepath.Join(directory, "Makefile"))
	return err != nil || regexp.MustCompile(`(?m)^`+regexp.QuoteMeta(name)+`:`).Match(data)
}

// SelectsTests は、端末かテストを選んだmake testとmake check-testかを返す。
func (m Make) SelectsTests(name string) bool {
	return (name == "test" || name == "check-test") && m.Value("SIM")+m.Value("ONLY") != ""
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
