package guards

import (
	"encoding/json"
	"os"
	"slices"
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
