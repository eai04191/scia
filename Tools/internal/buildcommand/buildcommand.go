// Package buildcommand は、swift、xcodebuild、makeの呼び出しが、2つ以上のファイルをコンパイルするかビルドした結果を走らせるものかを、名前と引数から決める。
package buildcommand

import (
	"path/filepath"
	"regexp"
	"slices"
	"strings"
)

// Resolve は、xcrun経由の呼び出しを、xcrunが起動するコマンドの名前と引数にする。swift-buildのように、swiftのサブコマンドの本体を呼ぶものは、swiftの呼び出しにする。コンパイラーの本体を呼ぶものは、swiftcの呼び出しにする。
func Resolve(name string, args []string) (string, []string) {
	if name == "xcrun" {
		name, args = xcrunTool(args)
		name = filepath.Base(name)
	}
	if subcommand, found := strings.CutPrefix(name, "swift-"); found && slices.Contains(swiftSubcommands, subcommand) {
		return "swift", append([]string{subcommand}, args...)
	}
	if name == "swift-frontend" || (name == "swift" && len(args) > 0 && args[0] == "-frontend") {
		return "swiftc", args
	}
	return name, args
}

var swiftSubcommands = []string{"build", "test", "run", "package"}

// Compiles は、Resolveの返す形の呼び出しで、手元のMacに負荷をかけるビルドかテストが走るかを返す。照会と、1ファイルだけのコンパイルは含まない。
func Compiles(name string, args []string) bool {
	switch name {
	case "swift":
		return len(args) > 0 && swiftCompiles(args[0], args[1:])
	case "swiftc":
		return swiftcCompiles(args)
	case "xcodebuild":
		return xcodebuildCompiles(args)
	}
	return false
}

// シェルが展開すると、2つ以上のファイルになりうる引数
var manyFiles = regexp.MustCompile(`\$[@*]|\$\{[@*]\}|\$\{\w+\[[@*]\]\}|\$\((?:[^()]|\([^()]*\))*\.swift|[*?{].*\.swift$`)

// MayCompile は、シェルが展開する前の文面にある呼び出しが、展開するとCompilesになりうるかを返す。
func MayCompile(name string, args []string) bool {
	if name == "swiftc" {
		return slices.ContainsFunc(args, manyFiles.MatchString) || swiftcCompiles(strings.Fields(strings.Join(args, " ")))
	}
	return Compiles(name, args)
}
func swiftCompiles(subcommand string, args []string) bool {
	switch subcommand {
	case "build", "test":
		return !containsAny(args, "--help", "-h", "-help", "--version", "--show-bin-path", "--show-codecov-path")
	case "run":
		// 実行ファイルの名前よりあとの引数は、その実行ファイルのもの。
		return len(args) == 0 || !containsAny(args[:1], "--help", "-h", "-help", "--version")
	case "package":
		return packageCompiles(args)
	}
	return false
}

// PackagePath は、swiftの呼び出しから--package-pathを外し、その値と残りの引数を返す。swiftは、ほかの引数を読む前にその場所へ移るので、その場所で残りの引数を渡すのと同じになる。
func PackagePath(args []string) (string, []string) {
	// swift runで起動するものは、もとの場所で走る。
	if len(args) == 0 || args[0] == "run" {
		return "", args
	}
	for i, arg := range args {
		if path, found := strings.CutPrefix(arg, "--package-path="); found {
			return path, slices.Concat(args[:i], args[i+1:])
		}
		if arg == "--package-path" && i+1 < len(args) {
			return args[i+1], slices.Concat(args[:i], args[i+2:])
		}
	}
	return "", args
}
func containsAny(args []string, values ...string) bool {
	return slices.ContainsFunc(args, func(arg string) bool { return slices.Contains(values, arg) })
}

// 値を次の引数で受け取る、swift packageのオプション
var packageValueOptions = []string{
	"--package-path", "--cache-path", "--config-path", "--security-path", "--scratch-path", "--build-path", "--swift-sdk", "--swift-sdks-path", "--sdk", "--toolset", "--toolchain", "--triple",
	"-c", "--configuration", "-Xcc", "-Xswiftc", "-Xlinker", "-Xcxx", "-j", "--jobs", "--netrc-file", "--manifest-cache", "--default-registry-url", "--pkg-config-path", "--resolver-fingerprint-checking", "--resolver-signing-entity-checking",
}

// コンパイルしないswift packageのサブコマンド。プラグインが足すサブコマンドは、何をするか分からないので入れない
var packageQueries = []string{
	"add-dependency", "add-product", "add-setting", "add-target", "add-target-dependency", "add-target-plugin", "archive-source", "clean", "completion-tool", "compute-checksum", "config",
	"describe", "dump-package", "edit", "init", "purge-cache", "reset", "resolve", "show-dependencies", "show-executables", "show-traits", "tools-version", "unedit", "update",
}

func packageCompiles(args []string) bool {
	for i := 0; i < len(args); i++ {
		switch {
		case slices.Contains(packageValueOptions, args[i]):
			i++
		case strings.HasPrefix(args[i], "-"):
		default:
			return !slices.Contains(packageQueries, args[i]) && !containsAny(args[i+1:], "--help", "-h", "--list")
		}
	}
	return false
}
func swiftcCompiles(args []string) bool {
	sources := 0
	for i, arg := range args {
		switch {
		case strings.HasPrefix(arg, "@"), strings.HasSuffix(arg, "filelist"):
			return true
		case strings.HasSuffix(arg, ".swift") && (i == 0 || args[i-1] != "-o"):
			sources++
		}
	}
	return sources > 1
}

// ビルドせずに終わる、xcodebuildのオプション。ほかのオプションのあとに書いても働く
var xcodebuildQueries = []string{
	"-version", "-list", "-help", "-h", "-usage", "-license", "-showsdks", "-showBuildSettings", "-showBuildSettingsForIndex", "-showdestinations", "-showTestPlans", "-showComponent", "-checkFirstLaunchStatus",
	"-resolvePackageDependencies", "-exportArchive", "-exportNotarizedApp", "-importLocalizations", "-create-xcframework", "-runFirstLaunch", "-prepareDeviceSupport", "-find-executable", "-find-library",
	"-downloadPlatform", "-downloadAllPlatforms", "-downloadComponent", "-importPlatform", "-importComponent", "-deleteComponent",
}
var xcodebuildActions = []string{"build", "build-for-testing", "analyze", "archive", "test", "test-without-building", "docbuild", "installsrc", "installhdrs", "install", "clean"}

// 値がアクションと同じ名前になりうるオプション
var xcodebuildNameOptions = []string{"-scheme", "-target", "-project", "-workspace", "-configuration", "-testPlan", "-derivedDataPath", "-archivePath", "-resultBundlePath"}

func xcodebuildCompiles(args []string) bool {
	if containsAny(args, xcodebuildQueries...) {
		return false
	}
	cleans := false
	for i, arg := range args {
		if !slices.Contains(xcodebuildActions, arg) || (i > 0 && slices.Contains(xcodebuildNameOptions, args[i-1])) {
			continue
		}
		if arg != "clean" {
			return true
		}
		cleans = true
	}
	// アクションを書かないとビルドになる。
	return !cleans
}

// xcrunTool は、xcrunが起動するコマンドと、その引数を返す。起動しない呼び出しでは空を返す。
func xcrunTool(args []string) (string, []string) {
	for i := 0; i < len(args); i++ {
		switch option := strings.TrimLeft(args[i], "-"); {
		case !strings.HasPrefix(args[i], "-"):
			return args[i], args[i+1:]
		case option == "sdk" || option == "toolchain":
			i++
		case option == "f" || option == "find" || option == "h" || option == "help" || option == "version" || strings.HasPrefix(option, "show-"):
			return "", nil
		}
	}
	return "", nil
}
