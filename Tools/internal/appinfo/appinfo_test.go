package appinfo

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestExistingOutputs(t *testing.T) {
	root := filepath.Join("..", "..", "..")
	data, err := os.ReadFile(filepath.Join(root, "Config/app-info.json"))
	if err != nil {
		t.Fatal(err)
	}
	info, err := Read(data)
	if err != nil {
		t.Fatal(err)
	}
	for path, result := range map[string]string{"App/Sources/Settings/AppInfo.generated.swift": Swift(info), "Packages/SciaCore/Sources/SciaCore/AppName.generated.swift": Core(info)} {
		old, err := os.ReadFile(filepath.Join(root, path))
		if err != nil {
			t.Fatal(err)
		}
		if result != string(old) {
			t.Fatalf("generated output changed: %s", path)
		}
	}
	old, err := os.ReadFile(filepath.Join(root, "README.md"))
	if err != nil {
		t.Fatal(err)
	}
	result, err := Readme(info, string(old))
	if err != nil || result != string(old) {
		t.Fatalf("README changed: %v", err)
	}
	for _, bad := range []string{strings.Replace(string(data), `"https://`, `"http://`, 1), strings.Replace(string(data), `"email":`, `"unknown":`, 1), strings.Replace(string(data), `"eai@stellaria.network"`, `"invalid"`, 1)} {
		if _, err := Read([]byte(bad)); err == nil {
			t.Fatal("accepted invalid config")
		}
	}
}
func TestMarkers(t *testing.T) {
	for _, text := range []string{"", "<!-- /generated:x --><!-- generated:x -->", "<!-- generated:x --><!-- generated:x --><!-- /generated:x -->"} {
		if _, err := replace(text, "x", "content"); err == nil {
			t.Fatal(text)
		}
	}
}
