package refguard

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestMissingChecksAndApprovalBlockUpdate(t *testing.T) {
	root := t.TempDir()
	t.Chdir(root)
	for _, args := range [][]string{{"init", "-q", "-b", "main"}, {"config", "user.name", "Fixture"}, {"config", "user.email", "fixture@example.invalid"}, {"commit", "--allow-empty", "-qm", "base"}} {
		if out, err := exec.Command("git", args...).CombinedOutput(); err != nil {
			t.Fatalf("%v %s", err, out)
		}
	}
	launcher := filepath.Join(root, "run")
	if err := os.WriteFile(launcher, []byte("#!/bin/sh\ncase \"$1 $2\" in\n'check-stamp missing') printf '%s' \"$FIXTURE_CHECKS\";;\n'human-review missing') printf '%s' \"$FIXTURE_APPROVAL\";;\n*) exit 90;;\nesac\n"), 0755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("FIXTURE_CHECKS", "make check\nmake test\n")
	t.Setenv("FIXTURE_APPROVAL", "")
	g := guard{"main", launcher}
	if err := g.check("HEAD"); err == nil || !strings.Contains(err.Error(), "make checkとmake testが通っていない") {
		t.Fatalf("checks: %v", err)
	}
	t.Setenv("FIXTURE_CHECKS", "")
	t.Setenv("FIXTURE_APPROVAL", "README.md\n")
	if err := g.check("HEAD"); err == nil || !strings.Contains(err.Error(), "人が承認していない") {
		t.Fatalf("approval: %v", err)
	}
	t.Setenv("FIXTURE_APPROVAL", "")
	if err := g.check("HEAD"); err != nil {
		t.Fatal(err)
	}
	g.launcher = filepath.Join(root, "missing-command")
	if err := g.check("HEAD"); err == nil || !strings.Contains(err.Error(), "調べられなかった") {
		t.Fatalf("missing command passed: %v", err)
	}
}
