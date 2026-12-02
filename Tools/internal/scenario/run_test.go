package scenario

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCollectEventsKeepsCommandsAndRejectsAgentErrors(t *testing.T) {
	for _, subtype := range []string{"success", "error_during_execution"} {
		t.Run(subtype, func(t *testing.T) {
			dir := t.TempDir()
			events := `not json
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"first\nsecond"}},{"type":"tool_use","name":"Read","input":{"file_path":"shot"}}]}}
{"type":"result","subtype":"` + subtype + `","result":"report text","num_turns":3,"duration_ms":2500}
`
			os.WriteFile(filepath.Join(dir, "events.jsonl"), []byte(events), 0644)
			err := collectEvents(dir)
			if (err == nil) != (subtype == "success") {
				t.Fatalf("result: %v", err)
			}
			for name, want := range map[string]string{"commands.txt": "first second\n", "report.md": "report text"} {
				data, err := os.ReadFile(filepath.Join(dir, name))
				if err != nil || string(data) != want {
					t.Fatalf("%s: %q %v", name, data, err)
				}
			}
		})
	}
}
func TestMissingResultFails(t *testing.T) {
	dir := t.TempDir()
	os.WriteFile(filepath.Join(dir, "events.jsonl"), []byte("{}\n"), 0644)
	if err := collectEvents(dir); err == nil || !strings.Contains(err.Error(), "結果を読めない") {
		t.Fatal(err)
	}
}
