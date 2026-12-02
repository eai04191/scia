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
