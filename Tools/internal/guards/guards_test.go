package guards

import (
	"encoding/json"
	"os"
	"path/filepath"
	"scia.tools/internal/transcript"
	"slices"
	"strings"
	"testing"
)

func TestCommands(t *testing.T) {
	data, err := os.ReadFile("testdata/sim-commands.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases map[string][]string
	if err = json.Unmarshal(data, &cases); err != nil {
		t.Fatal(err)
	}
	for command, want := range cases {
		if got := DirectOperations(command, "simctl"); !slices.Equal(got, want) {
			t.Errorf("%s: %v want %v", command, got, want)
		}
	}
}
func TestReports(t *testing.T) {
	data, err := os.ReadFile("testdata/report-image.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases []struct {
		Turn         []transcript.Entry
		Last, Reason string
	}
	if err = json.Unmarshal(data, &cases); err != nil {
		t.Fatal(err)
	}
	for i, c := range cases {
		if got := Judge(c.Turn, c.Last); got != c.Reason {
			t.Errorf("case %d: got %q want %q", i, got, c.Reason)
		}
	}
}
func TestLastTurn(t *testing.T) {
	path := filepath.Join(t.TempDir(), "session.jsonl")
	text := `{"type":"user","message":{"content":"old"}}` + "\n" + `{"type":"assistant","message":{"content":"` + strings.Repeat("あ", 70000) + `"}}` + "\n" + `{"type":"user","message":{"content":"new"}}` + "\ninvalid\n" + `{"type":"assistant","message":{"content":[{"type":"text","text":"最後"}]}}`
	if err := os.WriteFile(path, []byte(text), 0600); err != nil {
		t.Fatal(err)
	}
	turn, err := LastTurn(path)
	if err != nil || len(turn) != 2 || turn[0].Message.Content.Text("") != "new" {
		t.Fatalf("%v %v", turn, err)
	}
}
