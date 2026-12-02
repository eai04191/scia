package tool

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestLauncherChecksSourceBeforeRunningCachedBinary(t *testing.T) {
	_, source, _, _ := runtime.Caller(0)
	launcher, err := os.ReadFile(filepath.Join(filepath.Dir(source), "../../run"))
	if err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	dir := filepath.Join(root, "Tools/cmd/example")
	if err := os.MkdirAll(dir, 0755); err != nil {
		t.Fatal(err)
	}
	write := func(path, content string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(root, path), []byte(content), 0644); err != nil {
			t.Fatal(err)
		}
	}
	write("Tools/run", string(launcher))
	write("Tools/go.mod", "module launcher.fixture\n\ngo 1.25.0\n")
	write("Tools/cmd/example/main.go", `package main
import ("fmt"; "os")
func main() { fmt.Println("executed-current-source"); os.Exit(37) }
`)
	run := func() (string, error) {
		cmd := exec.Command("/bin/sh", filepath.Join(root, "Tools/run"), "example")
		cmd.Dir = root
		data, err := cmd.CombinedOutput()
		return string(data), err
	}
	output, err := run()
	if Code(err) != 37 || strings.TrimSpace(output) != "executed-current-source" {
		t.Fatalf("launcher lost output or exit status: %q, %v", output, err)
	}
	write("Tools/cmd/example/main.go", "package main\nfunc main() { var x int = false; _ = x }\n")
	output, err = run()
	if err == nil || strings.Contains(output, "executed-current-source") {
		t.Fatalf("launcher executed stale binary after a type error: %q, %v", output, err)
	}
}

func TestLauncherPreservesHookIndex(t *testing.T) {
	_, source, _, _ := runtime.Caller(0)
	launcher, err := os.ReadFile(filepath.Join(filepath.Dir(source), "../../run"))
	if err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, "Tools/cmd/example"), 0755); err != nil {
		t.Fatal(err)
	}
	for name, content := range map[string]string{
		"Tools/run":    string(launcher),
		"Tools/go.mod": "module launcher.fixture\n\ngo 1.25.0\n",
		"Tools/cmd/example/main.go": `package main
import ("fmt"; "os")
func main() { fmt.Print(os.Getenv("GIT_INDEX_FILE")) }
`,
	} {
		if err := os.WriteFile(filepath.Join(root, name), []byte(content), 0644); err != nil {
			t.Fatal(err)
		}
	}
	git := func(dir string, args ...string) {
		t.Helper()
		cmd := exec.Command("git", args...)
		cmd.Dir = dir
		if output, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("git %v: %v\n%s", args, err, output)
		}
	}
	git(root, "init", "-q")
	git(root, "add", ".")
	git(root, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture")
	other := filepath.Join(t.TempDir(), "checkout")
	git(root, "clone", "-q", "--local", root, other)
	git(other, "update-index", "--refresh")
	before, err := os.ReadFile(filepath.Join(other, ".git/index"))
	if err != nil {
		t.Fatal(err)
	}
	index := filepath.Join(t.TempDir(), "index")
	if err := os.WriteFile(index, before, 0644); err != nil {
		t.Fatal(err)
	}
	for _, phase := range []string{"first build", "cached build"} {
		cmd := exec.Command("/bin/sh", filepath.Join(root, "Tools/run"), "example")
		cmd.Dir = other
		cmd.Env = append(os.Environ(), "GIT_DIR="+filepath.Join(root, ".git"), "GIT_INDEX_FILE="+index)
		output, err := cmd.CombinedOutput()
		if err != nil || string(output) != index {
			t.Fatalf("%s: hook environment was lost: %q, %v", phase, output, err)
		}
		after, err := os.ReadFile(index)
		if err != nil {
			t.Fatal(err)
		}
		if string(after) != string(before) {
			t.Fatalf("%s: launcher rewrote the caller's index", phase)
		}
	}
}
