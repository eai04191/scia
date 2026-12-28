package buildcommand_test

import (
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/buildcommand"
	"scia.tools/internal/shelltext"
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
	for name := range defined {
		if buildcommand.GoalNamed(name).Place != buildcommand.Plain {
			continue
		}
		cmd := exec.Command("make", "-n", name)
		cmd.Dir = root
		// make testの中では、外のmakeの引数が環境変数で届く。
		cmd.Env = slices.DeleteFunc(os.Environ(), func(value string) bool { return strings.HasPrefix(value, "MAKE") || strings.HasPrefix(value, "MFLAGS") })
		out, err := cmd.Output()
		if err != nil {
			t.Fatalf("make -n %s: %v", name, err)
		}
		for _, c := range shelltext.Commands(string(out), root) {
			if buildcommand.Compiles(buildcommand.Resolve(c.Name(), c.Words[1:])) || (c.Name() == "run" && buildcommand.ToolCompiles(c.Words[1:])) {
				t.Errorf("make %s compiles here: %v", name, c.Words)
			}
		}
	}
	for _, name := range buildcommand.CompilingGoals() {
		if !defined[name] {
			t.Errorf("make %s does not exist", name)
		}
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

func TestMakePlaces(t *testing.T) {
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
		places := buildcommand.ParseMake(strings.Fields(text)).Places(root)
		if got := slices.Contains(places, buildcommand.Remote); got != want {
			t.Errorf("make %s: %v", text, places)
		}
	}
}
