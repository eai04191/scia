package steptime

import (
	"os"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
	"testing"
)

func TestRecordAndChildExit(t *testing.T) {
	path := filepath.Join(t.TempDir(), "steps")
	t.Setenv("SCIA_STEP_LOG", path)
	if code := tool.Code(Run([]string{"run", "lint", "sh", "-c", "exit 37"})); code != 37 {
		t.Fatalf("exit %d", code)
	}
	if err := Run([]string{"place", "remote runner"}); err != nil {
		t.Fatal(err)
	}
	if err := Run([]string{"record", "app-tests", "100", "0", "130"}); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(string(data), "\n")
	fields := strings.Split(lines[0], "\t")
	if len(fields) != 4 || fields[1] != "lint" || fields[3] != "37" {
		t.Fatalf("row %q", lines[0])
	}
	if strings.Join(lines[1:], "\n") != "place\tremote runner\n100\tapp-tests\t30\tok\n" {
		t.Fatalf("rows %q", data)
	}
}
