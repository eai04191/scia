package symboldata

import (
	"reflect"
	"testing"
)

func TestBuild(t *testing.T) {
	d, err := Build([]Category{{Key: "all"}, {Key: "draw", Icon: "pencil"}}, map[string]map[string]string{"year": {"iOS": "26.0"}}, map[string]string{"a": "year", "a.ja": "year", "b.ja": "year", "restricted": "year"}, map[string][]string{"a": {"all", "draw"}}, map[string][]string{"a": {"one", "two"}}, map[string][]string{"a": {"two", "three"}}, map[string]string{"restricted": "rule"}, []string{"a", "a.ja", "b.ja", "restricted", "missing"})
	if err != nil {
		t.Fatal(err)
	}
	if len(d.Symbols) != 2 || d.Symbols[1].Name != "b.ja" || !reflect.DeepEqual(d.Symbols[0].Keywords, []string{"one", "two", "three"}) || !reflect.DeepEqual(d.Symbols[0].Categories, []int{0}) {
		t.Fatalf("%+v", d)
	}
}
