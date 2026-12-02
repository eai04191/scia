package appinfo

import (
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func dependencyFixture(t *testing.T) (Info, map[string]dependencyPin) {
	d := Dependency{Identity: "library", Source: "https://example.com/library.git", LicenseFiles: map[string]string{"LICENSE": fmt.Sprintf("%x", sha256.Sum256([]byte("license")))}, Publication: Publication{Kind: "omit", Reason: "配布対象に含まれない", EvidenceURL: "https://example.com/LICENSE"}}
	p := dependencyPin{Identity: d.Identity, Location: d.Source, Kind: "remoteSourceControl"}
	p.State.Revision = "abc"
	p.Checkout = t.TempDir()
	if err := os.WriteFile(filepath.Join(p.Checkout, "LICENSE"), []byte("license"), 0644); err != nil {
		t.Fatal(err)
	}
	return Info{Dependencies: []Dependency{d}}, map[string]dependencyPin{d.Identity: p}
}
func TestDependencyDecisions(t *testing.T) {
	cases := []struct {
		name   string
		change func(*Info, map[string]dependencyPin)
		want   string
	}{
		{"omit", func(*Info, map[string]dependencyPin) {}, ""},
		{"include", func(i *Info, _ map[string]dependencyPin) {
			i.Licenses = []License{{ID: "license", App: true}}
			i.Dependencies[0].Publication = Publication{Kind: "include", LicenseID: "license"}
		}, ""},
		{"added", func(i *Info, _ map[string]dependencyPin) { i.Dependencies = nil }, "掲載判断がありません"},
		{"removed", func(_ *Info, p map[string]dependencyPin) { delete(p, "library") }, "削除済み"},
		{"updated", func(_ *Info, p map[string]dependencyPin) {
			v := p["library"]
			v.State.Revision = "def"
			p["library"] = v
		}, ""},
		{"source changed", func(_ *Info, p map[string]dependencyPin) {
			v := p["library"]
			v.Location = "https://example.com/other.git"
			p["library"] = v
		}, "取得先"},
		{"empty reason", func(i *Info, _ map[string]dependencyPin) { i.Dependencies[0].Publication.Reason = "  " }, "reason"},
		{"missing evidence", func(i *Info, _ map[string]dependencyPin) { i.Dependencies[0].Publication.EvidenceURL = "" }, "evidenceURL"},
		{"mixed omit", func(i *Info, _ map[string]dependencyPin) { i.Dependencies[0].Publication.LicenseID = "license" }, "licenseId"},
		{"missing license", func(i *Info, _ map[string]dependencyPin) {
			i.Dependencies[0].Publication = Publication{Kind: "include", LicenseID: "missing"}
		}, "licenseId"},
		{"not in app", func(i *Info, _ map[string]dependencyPin) {
			i.Licenses = []License{{ID: "license"}}
			i.Dependencies[0].Publication = Publication{Kind: "include", LicenseID: "license"}
		}, "アプリ掲載対象"},
		{"duplicate dependency", func(i *Info, _ map[string]dependencyPin) { i.Dependencies = append(i.Dependencies, i.Dependencies[0]) }, "重複"},
		{"duplicate license", func(i *Info, _ map[string]dependencyPin) { i.Licenses = []License{{ID: "same"}, {ID: "same"}} }, "重複"},
		{"unknown decision", func(i *Info, _ map[string]dependencyPin) { i.Dependencies[0].Publication.Kind = "skip" }, "includeかomit"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			info, pins := dependencyFixture(t)
			tc.change(&info, pins)
			err := compareDependencies(info, pins)
			if tc.want == "" {
				if err != nil {
					t.Fatal(err)
				}
			} else if err == nil || !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("want %q, got %v", tc.want, err)
			}
		})
	}
}
func TestDependencyGraph(t *testing.T) {
	_, pins := dependencyFixture(t)
	pin := pins["library"]
	remote := dependencyGraph{Identity: pin.Identity, URL: pin.Location, Path: pin.Checkout}
	root := dependencyGraph{Dependencies: []dependencyGraph{{Identity: "local", URL: "/workspace/local", Dependencies: []dependencyGraph{remote}}}}
	found, err := graphPins(root, []dependencyPin{pin})
	if err != nil || len(found) != 1 || found[pin.Identity].Checkout != pin.Checkout {
		t.Fatalf("transitive dependency: %v %v", found, err)
	}
	if _, err := graphPins(root, nil); err == nil {
		t.Fatal("accepted missing lock entry")
	}
	if _, err := graphPins(dependencyGraph{}, []dependencyPin{pin}); err == nil {
		t.Fatal("accepted stale lock entry")
	}
	if _, err := graphPins(root, []dependencyPin{pin, pin}); err == nil {
		t.Fatal("accepted duplicate pin")
	}
	pin.Kind = "registry"
	if _, err := graphPins(root, []dependencyPin{pin}); err == nil {
		t.Fatal("accepted unsupported pin")
	}
	if _, err := graphPins(dependencyGraph{}, nil); err != nil {
		t.Fatal(err)
	}
}
func TestReadDependencySchema(t *testing.T) {
	data, err := os.ReadFile(filepath.Join("..", "..", "..", "Config", "app-info.json"))
	if err != nil {
		t.Fatal(err)
	}
	for _, key := range []string{"licenseFiles", "reason", "evidenceURL"} {
		bad := strings.Replace(string(data), `"`+key+`":`, `"typo":`, 1)
		if _, err := Read([]byte(bad)); err == nil {
			t.Fatalf("accepted misspelled %s", key)
		}
	}
	var raw map[string]json.RawMessage
	if err := json.Unmarshal(data, &raw); err != nil {
		t.Fatal(err)
	}
	raw["dependencies"] = json.RawMessage(`[{"identity":"library","source":"https://example.com","licenseFiles":{"LICENSE":"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"},"publication":null}]`)
	bad, err := json.Marshal(raw)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := Read(bad); err == nil {
		t.Fatal("accepted null publication")
	}
}

func TestReadDependencyPinsChecksManifest(t *testing.T) {
	root := t.TempDir()
	packagePath := filepath.Join(root, "Package")
	if err := os.MkdirAll(filepath.Join(packagePath, "Sources", "Library"), 0755); err != nil {
		t.Fatal(err)
	}
	write := func(path, text string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(root, path), []byte(text), 0644); err != nil {
			t.Fatal(err)
		}
	}
	write("project.yml", "name: LicenseCheck\npackages:\n  Library:\n    path: Package\n")
	write("Package/Sources/Library/Library.swift", "public struct Library {}\n")
	manifest := "// swift-tools-version:6.2\nimport PackageDescription\nlet package = Package(name: \"Library\", dependencies: [%s], targets: [.target(name: \"Library\")])\n"
	write("Package/Package.swift", fmt.Sprintf(manifest, ""))
	pins, err := readDependencyPins(root)
	if err != nil || len(pins) != 0 {
		t.Fatalf("local package without external dependencies: %v %v", pins, err)
	}
	write("Package/Package.swift", fmt.Sprintf(manifest, `.package(path: "../Missing")`))
	if _, err := readDependencyPins(root); err == nil {
		t.Fatal("accepted an unresolved dependency declaration without Package.resolved")
	}
	write("project.yml", "name: LicenseCheck\npackages:\n  Remote:\n    url: https://example.com/library.git\n    exactVersion: 1.0.0\n")
	if _, err := readDependencyPins(root); err == nil || !strings.Contains(err.Error(), "リモートパッケージ") {
		t.Fatalf("silently ignored unsupported project dependency: %v", err)
	}
}
