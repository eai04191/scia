package settingscompat

import (
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func TestCompatibility(t *testing.T) {
	proto := "package scia.settings.v1;\nmessage M {\n oneof k {\n bool x = 1;\n }\n}\nmessage Value {\n oneof kind {\n bool b = 1;\n }\n}\n"
	before, err := Parse(proto)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(before, Oneofs{"scia.settings.v1.M.k": {"x"}, "scia.settings.v1.Value.kind": {"b"}}) {
		t.Fatal(before)
	}
	after, err := Parse(strings.ReplaceAll(strings.ReplaceAll(proto, "bool x = 1;", "bool x = 1;\n string y = 2;"), "bool b = 1;", "bool b = 1;\n string t = 2;"))
	if err != nil {
		t.Fatal(err)
	}
	if p := CompareOneofs(before, after); len(p) != 1 || !strings.Contains(p[0], "M.k") {
		t.Fatal(p)
	}
	values := []string{"x", "y"}
	old := map[string]Key{"a": {[]string{"text"}, &values}, "b": {[]string{"bool", "none"}, nil}, "c": {[]string{"text"}, nil}}
	for name, change := range map[string]func(map[string]Key){"delete": func(m map[string]Key) { delete(m, "a") }, "kind": func(m map[string]Key) { m["b"] = Key{[]string{"bool"}, nil} }, "value": func(m map[string]Key) { v := []string{"x"}; m["a"] = Key{[]string{"text"}, &v} }, "restrict": func(m map[string]Key) { m["c"] = Key{[]string{"text"}, &values} }} {
		t.Run(name, func(t *testing.T) {
			now := map[string]Key{}
			for k, v := range old {
				now[k] = v
			}
			change(now)
			if len(CompareKeys(old, now)) != 1 {
				t.Fatal(now)
			}
		})
	}
	if p := CompareKeys(old, old); len(p) != 0 {
		t.Fatal(p)
	}
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "a.proto"), []byte(proto), 0600); err != nil {
		t.Fatal(err)
	}
	if err := Run([]string{dir, dir, filepath.Join(dir, "absent"), filepath.Join(dir, "absent")}); err != nil {
		t.Fatal(err)
	}
}
