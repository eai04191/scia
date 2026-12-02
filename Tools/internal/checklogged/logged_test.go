package checklogged

import (
	"os"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
	"testing"
)

func TestFailureKeepsEarlyDiagnosticsAndTail(t *testing.T) {
	t.Setenv("SCIA_STEP_LOG", "")
	dir := t.TempDir()
	err := Run([]string{dir, "demo", "sh", "-c", "echo '✘ Test early() failed'; seq 1 200; echo 'FAIL: arbitrary'; exit 3"})
	if tool.Code(err) != 3 {
		t.Fatalf("%v", err)
	}
	data, err := os.ReadFile(filepath.Join(dir, "demo.failed"))
	if err != nil {
		t.Fatal(err)
	}
	for _, text := range []string{"==== 落ちた: demo", "✘ Test early() failed", "FAIL: arbitrary", "==== ここまで: demo"} {
		if !strings.Contains(string(data), text) {
			t.Errorf("missing %s", text)
		}
	}
}
func TestSuccessOnlyKeepsLog(t *testing.T) {
	t.Setenv("SCIA_STEP_LOG", "")
	dir := t.TempDir()
	if err := Run([]string{dir, "demo", "echo", "ok"}); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(filepath.Join(dir, "demo.log"))
	if err != nil || string(data) != "ok\n" {
		t.Fatalf("%q %v", data, err)
	}
	if _, err := os.Stat(filepath.Join(dir, "demo.failed")); !os.IsNotExist(err) {
		t.Fatal("failure artifact exists")
	}
}
