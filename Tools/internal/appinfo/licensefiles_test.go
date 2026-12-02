package appinfo

import (
	"crypto/sha256"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestLicenseChanges(t *testing.T) {
	for _, change := range []string{"revision", "source", "content", "newline", "added", "nested", "removed", "custom", "custom removed", "symlink", "missing checkout"} {
		t.Run(change, func(t *testing.T) {
			info, pins := dependencyFixture(t)
			pin := pins["library"]
			write := func(path, content string) {
				t.Helper()
				path = filepath.Join(pin.Checkout, path)
				if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
					t.Fatal(err)
				}
				if err := os.WriteFile(path, []byte(content), 0644); err != nil {
					t.Fatal(err)
				}
			}
			switch change {
			case "revision":
				pin.State.Revision = "new revision"
				pins["library"] = pin
			case "source":
				write("Source.swift", "// changed source")
			case "content":
				write("LICENSE", "different license")
			case "newline":
				write("LICENSE", "license\n")
			case "added":
				write("NOTICE.txt", "notice")
			case "nested":
				write("vendor/library/lIcEnCe.md", "license")
			case "removed":
				if err := os.Remove(filepath.Join(pin.Checkout, "LICENSE")); err != nil {
					t.Fatal(err)
				}
			case "custom", "custom removed":
				info.Dependencies[0].LicenseFiles["legal/terms.txt"] = fmt.Sprintf("%x", sha256.Sum256([]byte("old")))
				if change == "custom" {
					write("legal/terms.txt", "new")
				}
			case "symlink":
				if err := os.Symlink(filepath.Join(t.TempDir(), "missing"), filepath.Join(pin.Checkout, "NOTICE")); err != nil {
					t.Fatal(err)
				}
			case "missing checkout":
				pin.Checkout = filepath.Join(t.TempDir(), "missing")
				pins["library"] = pin
			}
			err := compareDependencies(info, pins)
			if change == "revision" || change == "source" {
				if err != nil {
					t.Fatal(err)
				}
			} else if err == nil {
				t.Fatal("accepted license change")
			}
		})
	}
}

func TestLicenseDiscovery(t *testing.T) {
	root := t.TempDir()
	for _, path := range []string{"LICENSE", "nested/COPYING.txt", "NOTICE.md", "licence", "terms.txt", "README.md", ".git/NOTICE"} {
		full := filepath.Join(root, path)
		if err := os.MkdirAll(filepath.Dir(full), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(full, []byte("abc"), 0644); err != nil {
			t.Fatal(err)
		}
	}
	files, err := readLicenseFiles(root, map[string]string{"terms.txt": ""})
	if err != nil {
		t.Fatal(err)
	}
	if len(files) != 5 {
		t.Fatalf("unexpected files: %v", files)
	}
	for _, path := range []string{"LICENSE", "nested/COPYING.txt", "NOTICE.md", "licence", "terms.txt"} {
		if files[path] != "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" {
			t.Fatalf("incorrect SHA-256: %s %v", path, files)
		}
	}
}

func TestLicenseFileValidation(t *testing.T) {
	hash := strings.Repeat("a", 64)
	for _, files := range []map[string]string{nil, {}, {"../LICENSE": hash}, {"/LICENSE": hash}, {".git/NOTICE": hash}, {"LICENSE": "invalid"}, {"LICENSE": strings.ToUpper(hash)}} {
		if err := validateLicenseFiles(files); err == nil {
			t.Fatalf("accepted %v", files)
		}
	}
}
