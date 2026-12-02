package buildutil

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

func TestBuildMetadataAndReleaseScheme(t *testing.T) {
	dir := t.TempDir()
	name := "An App/Info.plist"
	path := filepath.Join(dir, name)
	os.MkdirAll(filepath.Dir(path), 0755)
	data := `{"CFBundleURLTypes":[{"CFBundleURLName":"net.mizle.scia","CFBundleURLSchemes":["scia"]},{"CFBundleURLName":"net.mizle.scia.debug","CFBundleURLSchemes":["scia-debug"]}],"SciaDebugURLScheme":"scia-debug"}`
	if err := os.WriteFile(path, []byte(data), 0644); err != nil {
		t.Fatal(err)
	}
	if out, err := exec.Command("plutil", "-convert", "xml1", path).CombinedOutput(); err != nil {
		t.Fatalf("%v %s", err, out)
	}
	t.Setenv("TARGET_BUILD_DIR", dir)
	t.Setenv("INFOPLIST_PATH", name)
	t.Setenv("SCIA_GIT_BRANCH", "feature/test")
	t.Setenv("SCIA_GIT_COMMIT", "abc-dirty")
	t.Setenv("SCIA_SETTINGS_STORAGE", "feature/test#2")
	if err := EmbedBuildInfo(nil); err != nil {
		t.Fatal(err)
	}
	var info struct {
		SciaGitBranch, SciaGitCommit, SciaBuildDate, SciaSettingsStorage, SciaDebugURLScheme string
		URLTypes                                                                             []struct {
			Name string `json:"CFBundleURLName"`
		} `json:"CFBundleURLTypes"`
	}
	if err := ReadPlist(path, &info); err != nil {
		t.Fatal(err)
	}
	if info.SciaGitBranch != "feature/test" || info.SciaGitCommit != "abc-dirty" || info.SciaSettingsStorage != "feature/test#2" {
		t.Fatalf("%+v", info)
	}
	if _, err := time.Parse(time.RFC3339, info.SciaBuildDate); err != nil {
		t.Fatal(err)
	}
	t.Setenv("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "DEBUG OTHER")
	before, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := StripDebugScheme(nil); err != nil {
		t.Fatal(err)
	}
	after, err := os.ReadFile(path)
	if err != nil || string(before) != string(after) {
		t.Fatal("debug plist changed")
	}
	t.Setenv("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "OTHER")
	if err := StripDebugScheme(nil); err != nil {
		t.Fatal(err)
	}
	info.SciaDebugURLScheme = ""
	info.URLTypes = nil
	if err := ReadPlist(path, &info); err != nil {
		t.Fatal(err)
	}
	if info.SciaDebugURLScheme != "" || len(info.URLTypes) != 1 || info.URLTypes[0].Name != "net.mizle.scia" {
		t.Fatalf("%+v", info)
	}
	if err := StripDebugScheme(nil); err != nil {
		t.Fatal("second release pass:", err)
	}
}
