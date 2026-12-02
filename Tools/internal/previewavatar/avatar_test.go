package previewavatar

import (
	"encoding/json"
	"os"
	"reflect"
	"testing"
)

func TestFrames(t *testing.T) {
	svg, err := os.ReadFile("testdata/trail.svg")
	if err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile("testdata/frames.json")
	if err != nil {
		t.Fatal(err)
	}
	var want []string
	if err = json.Unmarshal(data, &want); err != nil {
		t.Fatal(err)
	}
	trail, err := NewTrail(string(svg), "fixture")
	if err != nil {
		t.Fatal(err)
	}
	for i, expected := range want {
		got, err := trail.Bent(float64(i) / 41)
		if err != nil || got != expected {
			t.Fatalf("frame %d differs: %v", i, err)
		}
	}
}
func TestShrink(t *testing.T) {
	var icon map[string]any
	if err := json.Unmarshal([]byte(`{"fill":{"linear-gradient":[],"orientation":{"start":{"x":0,"y":0},"stop":{"x":1,"y":1}}},"groups":[{"layers":[{}]}]}`), &icon); err != nil {
		t.Fatal(err)
	}
	if err := Shrink(icon, "fixture"); err != nil {
		t.Fatal(err)
	}
	fill := icon["fill"].(map[string]any)["orientation"].(map[string]any)
	if !reflect.DeepEqual(fill["start"], map[string]any{"x": 0.125, "y": 0.125}) {
		t.Fatal(fill)
	}
	group := icon["groups"].([]any)[0].(map[string]any)
	group["position"] = true
	if err := Shrink(icon, "fixture"); err == nil {
		t.Fatal("group position accepted")
	}
}
