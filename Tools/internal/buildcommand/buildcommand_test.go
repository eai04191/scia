package buildcommand

import (
	"strings"
	"testing"
)

func TestCompiles(t *testing.T) {
	for command, want := range map[string]bool{
		"swift build":                          true,
		"swift build --show-bin-path":          false,
		"swift build --help":                   false,
		"swift test --filter A":                true,
		"swift test list":                      true,
		"swift run tool --help":                true,
		"swift run --help":                     false,
		"swift run":                            true,
		"swift":                                false,
		"swift --version":                      false,
		"swift script.swift build":             false,
		"swift -e print(1)":                    false,
		"swift package resolve":                false,
		"swift package --package-path resolve": false,
		"swift package --package-path Packages/SciaCore show-dependencies --format json": false,
		"swift package --package-path resolve plugin lint":                               true,
		"swift package --disable-sandbox describe":                                       false,
		"swift package dump-symbol-graph":                                                true,
		"swift package plugin --list":                                                    false,
		"swift package generate-documentation":                                           true,

		"swiftc one.swift -o one":            false,
		"swiftc one.swift two.swift":         true,
		"swiftc @arguments":                  true,
		"swiftc -version":                    false,
		"swiftc one.swift -o strange.swift":  false,
		"swift-frontend -c a.swift b.swift":  true,
		"swift -frontend -c a.swift":         false,
		"swift -frontend -c a.swift b.swift": true,

		"xcodebuild":                                                   true,
		"xcodebuild -scheme Scia build":                                true,
		"xcodebuild -scheme build -showBuildSettings":                  false,
		"xcodebuild -project X.xcodeproj -scheme S -showBuildSettings": false,
		"xcodebuild -version":                                          false,
		"xcodebuild -resolvePackageDependencies -scheme Scia":          false,
		"xcodebuild -exportArchive -archivePath A":                     false,
		"xcodebuild -exportLocalizations -project X":                   true,
		"xcodebuild -scheme Scia clean":                                false,
		"xcodebuild -scheme Scia clean build":                          true,
		"xcodebuild -scheme clean -destination D":                      true,
		"xcodebuild -scheme Scia test-without-building":                true,
		"xcodebuild -scheme Scia -archivePath A archive":               true,
		"xcodebuild build-for-testing -scheme Scia":                    true,

		"xcrun swift test":                            true,
		"xcrun --sdk macosx swift build":              true,
		"xcrun -sdk macosx swiftc a.swift b.swift":    true,
		"xcrun -r /usr/bin/xcodebuild -scheme S":      true,
		"xcrun -f swift":                              false,
		"xcrun --find xcodebuild build":               false,
		"xcrun --sdk iphonesimulator --show-sdk-path": false,
		"xcrun simctl list":                           false,
		"xcrun swift --version":                       false,
		"xcrun":                                       false,
		"swiftlint lint":                              false,
		"swift-build -c release":                      true,
		"swift-package describe":                      false,
		"xcrun swift-test":                            true,
	} {
		words := strings.Fields(command)
		if got := Compiles(Resolve(words[0], words[1:])); got != want {
			t.Errorf("%s: %v, want %v", command, got, want)
		}
	}
}

func TestMayCompile(t *testing.T) {
	for _, tc := range []struct {
		args []string
		want bool
	}{
		{[]string{"a.swift"}, false},
		{[]string{"a.swift", "b.swift"}, true},
		{[]string{"a.swift b.swift"}, true},
		{[]string{"-typecheck", "Sources/*.swift"}, true},
		{[]string{"{a,b}.swift"}, true},
		{[]string{"$@"}, true},
		{[]string{"${files[@]}"}, true},
		{[]string{"$(find . -name '*.swift')"}, true},
		{[]string{"$(find $(pwd) -name '*.swift')"}, true},
		{[]string{"-sdk", "$(xcrun --show-sdk-path)", "$(pwd)/a.swift", "$X"}, false},
	} {
		if got := MayCompile("swiftc", tc.args); got != tc.want {
			t.Errorf("%q: %v", tc.args, got)
		}
	}
	if !MayCompile("swift", []string{"build"}) || MayCompile("swift", []string{"--version"}) {
		t.Error("swift")
	}
}
