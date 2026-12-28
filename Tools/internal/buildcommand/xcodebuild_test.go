package buildcommand_test

import (
	"scia.tools/internal/buildcommand"
	"slices"
	"strings"
	"testing"
)

func TestXcodebuildIsSplitIntoBuildAndTest(t *testing.T) {
	// 引数の中の空白は、_で書く。
	words := func(text string) []string {
		var args []string
		for _, word := range strings.Fields(text) {
			args = append(args, strings.ReplaceAll(word, "_", " "))
		}
		return args
	}
	for _, tc := range []struct{ args, remote, build, test, output, products string }{
		{
			"-scheme App -destination id=UDID,platform=iOS_Simulator -derivedDataPath DerivedData -only-testing:Tests/A -only-testing Tests/test -resultBundlePath out test",
			"-scheme App -destination generic/platform=iOS_Simulator -derivedDataPath DerivedData build-for-testing ARCHS=arm64",
			"-scheme App -destination id=UDID,platform=iOS_Simulator -derivedDataPath DerivedData build-for-testing",
			"-scheme App -destination id=UDID,platform=iOS_Simulator -derivedDataPath DerivedData -only-testing:Tests/A -only-testing Tests/test -resultBundlePath out test-without-building",
			"DerivedData/Build/Products/*.xctestrun", "DerivedData/Build/Products/Debug-iphonesimulator/*",
		},
		{
			"-scheme test -configuration Release -destination platform=macOS -derivedDataPath out clean build",
			"-scheme test -configuration Release -destination platform=macOS -derivedDataPath out clean build",
			"-scheme test -configuration Release -destination platform=macOS -derivedDataPath out clean build",
			"-scheme test -configuration Release -destination platform=macOS -derivedDataPath out",
			"", "out/Build/Products/Release/*",
		},
	} {
		x := buildcommand.ParseXcodebuild(words(tc.args))
		output, products := x.Files()
		for _, part := range []struct {
			name string
			got  []string
			want string
		}{{"remote", x.RemoteArguments(), tc.remote}, {"build", x.BuildArguments(), tc.build}, {"test", x.TestArguments(), tc.test}, {"output", output, tc.output}, {"products", products, tc.products}} {
			if want := words(part.want); !slices.Equal(part.got, want) {
				t.Errorf("%s of %s:\n%q, want\n%q", part.name, tc.args, part.got, want)
			}
		}
	}
}
