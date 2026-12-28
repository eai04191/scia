package buildcommand_test

import (
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/buildcommand"
	"slices"
	"strings"
	"testing"
)

func TestEveryTargetThatCompilesHasAPlace(t *testing.T) {
	root, err := filepath.Abs("../../..")
	if err != nil {
		t.Fatal(err)
	}
	makefile, err := os.ReadFile(filepath.Join(root, "Makefile"))
	if err != nil {
		t.Fatal(err)
	}
	defined := map[string]bool{}
	for _, m := range regexp.MustCompile(`(?m)^([a-z][a-z-]*):`).FindAllSubmatch(makefile, -1) {
		defined[string(m[1])] = true
	}
	if len(defined) < 40 {
		t.Fatalf("read only %d targets", len(defined))
	}
	// make test-toolsの中では、外のmakeの引数が環境変数で届く。
	for _, name := range []string{"MAKEFLAGS", "MFLAGS", "MAKEOVERRIDES"} {
		t.Setenv(name, "")
	}
	for name := range defined {
		if buildcommand.GoalNamed(name).Place != buildcommand.Plain {
			continue
		}
		cmd := exec.Command("make", "--dry-run", buildcommand.NoShell, name)
		cmd.Dir = root
		if err := cmd.Run(); err != nil {
			t.Fatalf("make --dry-run %s: %v", name, err)
		}
		if found := buildcommand.ParseMake([]string{name}).Discover(root).Discovered(); len(found) > 0 {
			t.Errorf("make %s compiles: add it to the table", name)
		}
	}
	for _, name := range buildcommand.CompilingGoals() {
		if !defined[name] {
			t.Errorf("make %s does not exist", name)
		}
	}
}

func TestTargetsOutsideTheTableAreFoundByTheirCommands(t *testing.T) {
	dir := t.TempDir()
	makefile := `MARK := $(shell touch shell-ran)
query:
	swift --version; xcodebuild -version
forced:
	+touch recipe-ran; swift build
internal:
	$(MAKE) test-on-sim
test-on-sim:
	xcodebuild test
loop:
	$(MAKE) loop
below:
	$(MAKE) -C Sub below
app:
	xcodebuild -scheme "$(NAME)" build
tool:
	Tools/run promo-record "$(SIM)"
	Tools/run test-dispatch remote-build -- xcodebuild build
sources:
	swiftc Sources/*.swift
mixed: app
	swift build
nested:
	$(MAKE) app
by-name:
	make lint
broken: missing
	swift build
`
	if err := os.Mkdir(filepath.Join(dir, "Sub"), 0755); err != nil {
		t.Fatal(err)
	}
	for path, text := range map[string]string{"Makefile": makefile, "Sub/Makefile": "below:\n\tswift build\n"} {
		if err := os.WriteFile(filepath.Join(dir, path), []byte(text), 0644); err != nil {
			t.Fatal(err)
		}
	}
	for name, want := range map[string]buildcommand.Place{
		"query": buildcommand.Plain, "app": buildcommand.Routed, "tool": buildcommand.Routed, "sources": buildcommand.Remote,
		"mixed": buildcommand.Remote, "nested": buildcommand.Routed, "by-name": buildcommand.Remote, "broken": buildcommand.Plain,
		"forced": buildcommand.Remote, "internal": buildcommand.Routed, "loop": buildcommand.Plain, "below": buildcommand.Remote,
		// 表の扱いは変えない。
		"lint": buildcommand.Remote, "check": buildcommand.Dispatched,
	} {
		if got := buildcommand.ParseMake([]string{name}).Discover(dir).Goal(name).Place; got != want {
			t.Errorf("make %s: %v, want %v", name, got, want)
		}
	}
	// 調べるだけで、Makefileに書かれたコマンドは走らせない。
	if ran, _ := filepath.Glob(filepath.Join(dir, "*-ran")); len(ran) > 0 {
		t.Errorf("ran a command: %v", ran)
	}
}

func TestParseMake(t *testing.T) {
	m := buildcommand.ParseMake([]string{"-C", "a", "-j", "4", "--no-print-directory", "ONLY=x y", "-kC", "b", "lint", "SIM:=s", "test"})
	if m.Directory != "a/b" || !slices.Equal(m.Arguments(), []string{"-j4", "--no-print-directory", "-k", "ONLY=x y", "SIM:=s", "lint", "test"}) || m.Value("ONLY") != "x y" {
		t.Errorf("%+v", m)
	}
	t.Setenv("SIM", "from the environment")
	if got := buildcommand.ParseMake([]string{"test"}).Value("SIM"); got != "from the environment" {
		t.Errorf("SIM: %q", got)
	}
}

func TestMakeRoutes(t *testing.T) {
	root, err := filepath.Abs("../../..")
	if err != nil {
		t.Fatal(err)
	}
	for text, want := range map[string]bool{
		"lint":                          true,
		"-f Makefile lint":              true,
		"-kf Makefile lint":             true,
		"-f" + root + "/Makefile lint":  true,
		"--file=Makefile lint":          true,
		"-p lint":                       true,
		"-f other.mk lint":              false,
		"--makefile=other.mk lint":      false,
		"-n lint":                       false,
		"-nk lint":                      false,
		"-nC . lint":                    false,
		"-C" + root + "/Tools/../ lint": true,
		"--dry-run lint":                false,
		"generate":                      false,
	} {
		routes := buildcommand.ParseMake(strings.Fields(text)).Routes(root)
		if got := slices.Contains(routes, "lint"); got != want {
			t.Errorf("make %s: %v", text, routes)
		}
	}
}

func TestTargetsThatReadABuildComeAfterOne(t *testing.T) {
	for text, want := range map[string]string{
		"index-lint":                      "build index-lint",
		"-j8 --jobs=2 -k lint index-lint": "-k lint build index-lint",
		"warnings index-lint":             "warnings index-lint",
		"-j4 build check-strings":         "build check-strings",
		"-j8 lint":                        "-j8 lint",
	} {
		if got := strings.Join(buildcommand.ParseMake(strings.Fields(text)).Rebuilt().Arguments(), " "); got != want {
			t.Errorf("make %s: %q, want %q", text, got, want)
		}
	}
	output, products := buildcommand.ParseMake(strings.Fields("DERIVED_DATA=/tmp/out menu-editor build warnings")).Files()
	if !slices.Equal(output, []string{"/tmp/out/menu-editor.html"}) || !slices.Equal(products, []string{"/tmp/out/Build/Products/Debug-iphonesimulator/Scia.app"}) {
		t.Errorf("%q %q", output, products)
	}
}
