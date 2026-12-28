package agentshim

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestFoldersThatAreSent(t *testing.T) {
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	for path, text := range map[string]string{
		"alone/Package.swift":                  "",
		"alone/Sources/a.swift":                "",
		"pair/Core/Package.swift":              `dependencies: [.package(path: "../Cache"), .package(url: "https://example.com/x", from: "1.0.0")]`,
		"pair/Cache/Package.swift":             "",
		"pair/tool/main.swift":                 "",
		"pair/tool/helper.swift":               "",
		"copy/project.yml":                     "",
		"copy/Packages/SciaCore/Package.swift": `.package(name: "MemoryCache", path: "../MemoryCache")`,
		"scia/.gitignore":                      "DerivedData/\n",
		"scia/project.yml":                     "",
		"scia/Packages/SciaCore/Package.swift": "",
		"scia/Packages/SciaCore/one.swift":     "",
		"scia/DerivedData/repro/Package.swift": "",
		"spread/Package.swift":                 `.package(path: "` + dir + `/scia/Packages/SciaCore")`,
		"scia/spread/Package.swift":            `.package(path: "../../alone")`,
	} {
		path = filepath.Join(dir, path)
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(text), 0644); err != nil {
			t.Fatal(err)
		}
	}
	if out, err := exec.Command("git", "init", "-q", filepath.Join(dir, "scia")).CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	for _, tc := range []struct{ directory, command, want string }{
		{"alone", "swift build", "E remote --root D/alone --"},
		{"alone/Sources", "swift build", "E remote --root D/alone --"},
		{".", "swift test --package-path alone", "E remote --root D/alone --"},
		{"pair/Core", "swift test", "E remote --root D/pair --"},
		{"copy/Packages/SciaCore", "swift test", "E remote --root D/copy --"},
		{"copy", "make -C Packages/SciaCore x", "E remote --root D/copy --"},
		{"scia/Packages/SciaCore", "swift test", "E remote --"},
		{"scia/DerivedData/repro", "swift build", "E remote --root D/scia/DerivedData/repro --"},
		{"$COPY", "swift build", "E remote --"},

		{"pair/tool", "swiftc main.swift helper.swift -o tool", "E remote --root D/pair/tool --"},
		{"pair", "swiftc tool/*.swift", "E remote --root D/pair --"},
		{"scia", "swiftc D/pair/tool/main.swift D/pair/tool/helper.swift -o D/pair/tool/tool", "cd D/pair/tool && E remote --root D/pair/tool --"},
		{"alone", "swiftc D/scia/Packages/SciaCore/one.swift D/scia/Packages/SciaCore/Package.swift", "cd D/scia && E remote --"},
		{"alone", "swiftc $S/a.swift $S/b.swift", "E remote --root D/alone --"},
		{"scia", "xcodebuild build", "E remote-build --"},
		{"scia", "xcodebuild archive", "E remote --"},
		{"pair/tool", "xcodebuild -project App.xcodeproj -scheme App test", "E remote-build --root D/pair/tool --"},
		{"pair/Core", "xcodebuild -project ../tool/App.xcodeproj", "E remote-build --root D/pair --"},

		{"spread", "swift build", "D/spread D/scia/Packages/SciaCore"},
		{"scia/spread", "swift build", "D/scia/spread D/alone"},
		{"alone", "swiftc Sources/a.swift D/scia/Packages/SciaCore/one.swift", "D/alone D/scia/Packages/SciaCore/one.swift"},
	} {
		command := strings.Fields(strings.ReplaceAll(tc.command, "D/", dir+"/"))
		got, _, err := Route("E", command, filepath.Join(dir, tc.directory))
		if refused := strings.HasPrefix(tc.want, "D/"); refused != (err != nil) {
			t.Errorf("%s: %s: %q %v", tc.directory, tc.command, got, err)
			continue
		} else if refused {
			got = err.Error()
		}
		if got = strings.ReplaceAll(got, dir+"/", "D/"); !strings.Contains(got, tc.want) || (err == nil && got != tc.want) {
			t.Errorf("%s: %s\n got %s\nwant %s", tc.directory, tc.command, got, tc.want)
		}
	}
}

func TestProjectsAndFilesInAnotherFolder(t *testing.T) {
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	for path, text := range map[string]string{
		"min/App.xcodeproj/project.pbxproj":      "",
		"min/x.xcconfig":                         "",
		"min/DerivedData/a.xctestrun":            "",
		"clones/lab/App.xcodeproj/project.pbx":   "",
		"clones/other/a":                         "",
		"clones/clone/.git/HEAD":                 "",
		"scia/.gitignore":                        "DerivedData/\n*.xcodeproj\n",
		"scia/project.yml":                       "",
		"scia/Packages/SciaCore/Package.swift":   "",
		"scia/Scia.xcodeproj/project.pbxproj":    "",
		"scia/Config/Cache.xcconfig":             "",
		"scia/repro/Repro.xcodeproj/project.pbx": "",
		"scia/DerivedData/probe.xcconfig":        "",
		"scia/DerivedData/probe/App.xcodeproj/a": "",
	} {
		path = filepath.Join(dir, path)
		if err := errors.Join(os.MkdirAll(filepath.Dir(path), 0755), os.WriteFile(path, []byte(text), 0644)); err != nil {
			t.Fatal(err)
		}
	}
	if out, err := exec.Command("git", "init", "-q", filepath.Join(dir, "scia")).CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	for _, tc := range []struct{ directory, command, want string }{
		{"scia", "xcodebuild -project D/min/App.xcodeproj -scheme App", "cd D/min && E remote-build --root D/min -- xcodebuild -derivedDataPath DerivedData -project App.xcodeproj -scheme App"},
		{"scia", "xcodebuild -project ../min/App.xcodeproj -derivedDataPath DerivedData/probe -resultBundlePath r.xcresult test", "cd D/min && E remote-build --root D/min -- xcodebuild -project App.xcodeproj -derivedDataPath DerivedData/probe -resultBundlePath D/scia/r.xcresult test"},
		{"min", "xcodebuild -project D/scia/Scia.xcodeproj -xcconfig D/scia/Config/Cache.xcconfig build", "cd D/scia && E remote-build -- xcodebuild -derivedDataPath DerivedData -project Scia.xcodeproj -xcconfig D/scia/Config/Cache.xcconfig build"},
		// ほかのリポジトリがあるフォルダーは、中のプロジェクトと一緒には送れない。
		{"clones", "xcodebuild -project lab/App.xcodeproj -scheme App build", "cd D/clones/lab && E remote-build --root D/clones/lab -- xcodebuild -derivedDataPath DerivedData -project App.xcodeproj -scheme App build"},
		{"clones/other", "xcodebuild -project ../lab/App.xcodeproj build", "cd D/clones/lab && E remote-build --root D/clones/lab -- xcodebuild -derivedDataPath DerivedData -project App.xcodeproj build"},
		// Scia.xcodeprojは、別のMacで作る。
		{"scia", "xcodebuild -project Scia.xcodeproj build", "E remote-build -- xcodebuild -derivedDataPath DerivedData -project Scia.xcodeproj build"},
		{"scia/Packages/SciaCore", "xcodebuild -project ../../Scia.xcodeproj -derivedDataPath ../../DerivedData build", "E remote-build -- xcodebuild -project ../../Scia.xcodeproj -derivedDataPath ../../DerivedData build"},
		// .gitignoreの対象のプロジェクトは、作業ツリーと一緒には送られない。
		{"scia", "xcodebuild -project repro/Repro.xcodeproj build", "E remote-build --include repro/Repro.xcodeproj -- xcodebuild -derivedDataPath DerivedData -project repro/Repro.xcodeproj build"},
		{"scia/repro", "xcodebuild -project Repro.xcodeproj -derivedDataPath ../DerivedData build", "E remote-build --include Repro.xcodeproj -- xcodebuild -project Repro.xcodeproj -derivedDataPath ../DerivedData build"},
		{"scia", "xcodebuild -project DerivedData/probe/App.xcodeproj build", "cd D/scia/DerivedData/probe && E remote-build --root D/scia/DerivedData/probe -- xcodebuild -derivedDataPath DerivedData -project App.xcodeproj build"},
		{"scia", "xcodebuild -scheme Scia -xcconfig /usr/share/dict/words -derivedDataPath DerivedData build", "E remote-build -- xcodebuild -scheme Scia -xcconfig /usr/share/dict/words -derivedDataPath DerivedData build"},

		{"scia", "xcodebuild -scheme Scia -xcconfig DerivedData/probe.xcconfig -derivedDataPath DerivedData build", "E remote-build --include DerivedData/probe.xcconfig -- xcodebuild -scheme Scia -xcconfig DerivedData/probe.xcconfig -derivedDataPath DerivedData build"},
		// ビルド済みのテストを走らせるだけのものは、何も送らず、打ったとおりに手元で走る。
		{"scia", "xcodebuild test-without-building -xctestrun D/min/DerivedData/a.xctestrun -destination id=X", "E remote-build -- xcodebuild test-without-building -xctestrun D/min/DerivedData/a.xctestrun -destination id=X"},
		{"scia", "xcodebuild -project D/min/App.xcodeproj -derivedDataPath D/min/DD test-without-building", "E remote-build -- xcodebuild -project D/min/App.xcodeproj -derivedDataPath D/min/DD test-without-building"},
		{"min", "xcodebuild -scheme App test-without-building", "E remote-build -- xcodebuild -scheme App test-without-building"},

		// hookは、変数を展開する前の文面を読む。
		{"scia", "xcodebuild -project $P/App.xcodeproj -derivedDataPath DerivedData build", "E remote-build -- xcodebuild -project '$P/App.xcodeproj' -derivedDataPath DerivedData build"},

		{"scia", "xcodebuild -scheme Scia -xcconfig D/min/x.xcconfig build", "D/min/x.xcconfig"},
		{"scia", "xcodebuild -scheme Scia CODE_SIGN_ENTITLEMENTS=../min/x.xcconfig build", "D/min/x.xcconfig"},
		{"scia", "xcodebuild -project D/min/App.xcodeproj -xcconfig Config/Cache.xcconfig build", "D/scia/Config/Cache.xcconfig"},
	} {
		command := strings.Fields(strings.ReplaceAll(tc.command, "D/", dir+"/"))
		prefix, routed, err := Route("E", command, filepath.Join(dir, tc.directory))
		got := prefix + " " + Words(routed)
		if refused := strings.HasPrefix(tc.want, "D/"); refused != (err != nil) {
			t.Errorf("%s: %s: %q %v", tc.directory, tc.command, got, err)
			continue
		} else if refused {
			got = err.Error()
		}
		if got = strings.ReplaceAll(got, dir+"/", "D/"); !strings.Contains(got, tc.want) || (err == nil && got != tc.want) {
			t.Errorf("%s: %s\n got %s\nwant %s", tc.directory, tc.command, got, tc.want)
		}
	}
}

func TestRootsThatAreTooWide(t *testing.T) {
	temporary, err := filepath.EvalSymlinks(os.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	for path, refused := range map[string]bool{"/": true, "/Users/x": true, temporary: true, filepath.Dir(temporary): true, filepath.Join(temporary, "a"): false, "/Users/x/a": false} {
		if err := CheckRoot(path); (err != nil) != refused {
			t.Errorf("%s: %v", path, err)
		}
	}
}

func TestReceivable(t *testing.T) {
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"plain", "scia/App"} {
		if err := os.MkdirAll(filepath.Join(dir, name), 0755); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(dir, "scia/.gitignore"), []byte("DerivedData/\n/out/\n"), 0644); err != nil {
		t.Fatal(err)
	}
	if out, err := exec.Command("git", "init", "-q", filepath.Join(dir, "scia")).CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	for _, tc := range []struct{ directory, command, want string }{
		{"scia", "xcodebuild -scheme Scia -derivedDataPath DerivedData test", "xcodebuild -scheme Scia -derivedDataPath DerivedData test"},
		{"scia/App", "xcodebuild -derivedDataPath ../out/x build", "xcodebuild -derivedDataPath ../out/x build"},
		{"scia", "xcodebuild -derivedDataPath D/scia/DerivedData/Mac build", "xcodebuild -derivedDataPath D/scia/DerivedData/Mac build"},
		{"scia", "xcodebuild -derivedDataPath build/DD build", "xcodebuild -derivedDataPath DerivedData/DD build"},
		{"scia", "xcodebuild -derivedDataPath D/DerivedData build", "xcodebuild -derivedDataPath DerivedData build"},
		{"scia", "xcodebuild -scheme Scia", "xcodebuild -derivedDataPath DerivedData -scheme Scia"},
		{"plain", "xcodebuild -derivedDataPath DD -quiet build", "xcodebuild -derivedDataPath DerivedData/DD -quiet build"},
		{"plain", "xcodebuild -derivedDataPath DerivedData/a build", "xcodebuild -derivedDataPath DerivedData/a build"},
		{"plain", "xcodebuild archive", "xcodebuild archive"},
		{"plain", "swift build", "swift build"},
	} {
		command := strings.Fields(strings.ReplaceAll(tc.command, "D/", dir+"/"))
		got := strings.ReplaceAll(strings.Join(receivable(command, filepath.Join(dir, tc.directory)), " "), dir+"/", "D/")
		if got != tc.want {
			t.Errorf("%s: %s\n got %s\nwant %s", tc.directory, tc.command, got, tc.want)
		}
	}
}

func TestProductsThatAreNotReceivedAreTold(t *testing.T) {
	t.Chdir(t.TempDir())
	if err := os.WriteFile("build.sh", []byte("set -e\nmake -j4 build\n"), 0755); err != nil {
		t.Fatal(err)
	}
	const app, built = "アプリは手元に届きません", "remote-buildで頼むと"
	for _, tc := range []struct {
		command []string
		want    string
	}{
		{[]string{"make", "build"}, ""},
		{[]string{"sh", "-c", "cd App && make build && ls"}, app},
		{[]string{"/bin/bash", "-c", "make strings"}, app},
		{[]string{"env", "A=1", "make", "warnings"}, app},
		{[]string{"nice", "make", "build"}, app},
		{[]string{"./build.sh"}, app},
		{[]string{"sh", "-c", "make lint && swift build && swift test --skip-build"}, ""},
		{[]string{"sh", "-c", "xcodebuild -scheme App build"}, built},
		{[]string{"xcodebuild", "-scheme", "App", "build"}, built},
		{[]string{"xcodebuild", "-version"}, ""},
		{[]string{"swift", "build", "-c", "release"}, "--output .build/release/<名前>"},
		{[]string{"swift", "test"}, ""},
	} {
		if got := Unreceived(tc.command); (got == "") != (tc.want == "") || !strings.Contains(got, tc.want) {
			t.Errorf("%q: %q", tc.command, got)
		}
	}
}
