package buildutil

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestWarningFiles(t *testing.T) {
	dir := t.TempDir()
	objects := filepath.Join(dir, "Build/Intermediates.noindex/Scia.build/Debug-iphonesimulator/Scia.build/Objects-normal/test")
	if err := os.MkdirAll(objects, 0755); err != nil {
		t.Fatal(err)
	}
	dia := filepath.Join(dir, "a.dia")
	source := "/tmp/A.swift"
	mapping := map[string]map[string]string{source: {"diagnostics": dia}}
	data, _ := json.Marshal(mapping)
	if err := os.WriteFile(filepath.Join(objects, "Scia-OutputFileMap.json"), data, 0600); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		content string
		failure bool
	}{{"DIAG\n/tmp/B.swift\nother warning\n", false}, {"DIAG\n/tmp/A.swift\nwarning text\n", true}, {"DIAG\n", false}} {
		if err := os.WriteFile(dia, []byte(c.content), 0600); err != nil {
			t.Fatal(err)
		}
		err := CheckWarnings([]string{dir, "test"})
		if (err != nil) != c.failure {
			t.Fatalf("%q: %v", c.content, err)
		}
	}
	if err := os.WriteFile(filepath.Join(objects, "Scia-OutputFileMap.json"), []byte("invalid"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := CheckWarnings([]string{dir, "test"}); err == nil {
		t.Fatal("invalid map passed")
	}
}
func TestKnownIdentifiers(t *testing.T) {
	source := "\"iPhone15,2\": x\nstatic let flatIdentifiers: Set<String> = [\"iPhone14,6\"]"
	ids, err := KnownIdentifiers(source)
	if err != nil || !ids["iPhone15,2"] || !ids["iPhone14,6"] || len(ids) != 2 {
		t.Fatalf("%v %v", ids, err)
	}
	if _, err := KnownIdentifiers("empty"); err == nil {
		t.Fatal("missing table passed")
	}
	if !Newer(Version("27.2"), Version("27.1")) || Newer(Version("27.1"), Version("27.1")) {
		t.Fatal("version comparison")
	}
}
