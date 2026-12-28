package buildcommand

import (
	"path/filepath"
	"slices"
	"strings"
)

// Xcodebuild は、xcodebuildの呼び出し。
type Xcodebuild struct {
	Actions []string
	// -projectか-workspaceの値。渡されていなければ空
	Project string
	// -derivedDataPathの値。渡されていなければ空
	DerivedData string
	// 端末の種類。シミュレーターなら「iOS Simulator」など。-destinationに書かれていなければ空
	Platform string
	// -destinationに書かれた、端末の識別子か名前
	Device        string
	args          []string
	configuration string
}

// 値を次の引数で受け取るオプションのうち、別のMacのビルドに渡さないもの
var testOnlyOptions = []string{"-only-testing", "-skip-testing", "-resultBundlePath", "-resultStreamPath"}

// ビルドの結果を置くフォルダーの、構成の名前に続く部分
var platformSuffixes = map[string]string{
	"macOS": "", "iOS": "-iphoneos", "iOS Simulator": "-iphonesimulator", "watchOS Simulator": "-watchsimulator", "tvOS Simulator": "-appletvsimulator", "visionOS Simulator": "-xrsimulator",
}

// ParseXcodebuild は、xcodebuildの引数を読む。
func ParseXcodebuild(args []string) Xcodebuild {
	x := Xcodebuild{args: args, configuration: "Debug"}
	for i, arg := range args {
		value := ""
		if i+1 < len(args) {
			value = args[i+1]
		}
		switch {
		case i > 0 && slices.Contains(xcodebuildNameOptions, args[i-1]):
		case arg == "-project", arg == "-workspace":
			x.Project = value
		case arg == "-derivedDataPath":
			x.DerivedData = value
		case arg == "-configuration":
			x.configuration = value
		case arg == "-destination":
			x.Platform, x.Device = destination(value)
		case slices.Contains(xcodebuildActions, arg):
			x.Actions = append(x.Actions, arg)
		}
	}
	if len(x.Actions) == 0 {
		x.Actions = []string{"build"}
	}
	return x
}

// destination は、-destinationの値から、端末の種類と、端末の識別子か名前を返す。
func destination(value string) (platform, device string) {
	for _, part := range strings.Split(strings.TrimPrefix(value, "generic/"), ",") {
		switch key, value, _ := strings.Cut(part, "="); key {
		case "platform":
			platform = value
		case "id", "name":
			device = value
		}
	}
	return platform, device
}

// Has は、アクションにactionがあるかを返す。
func (x Xcodebuild) Has(action string) bool { return slices.Contains(x.Actions, action) }

// Unroutable は、コンパイルだけを別のMacで走らせて、できたものを受け取ることのできないアクションがあれば、その名前を返す。
func (x Xcodebuild) Unroutable() string {
	for _, action := range x.Actions {
		if !slices.Contains([]string{"clean", "build", "build-for-testing", "test", "test-without-building"}, action) {
			return action
		}
	}
	return ""
}

// TestsOnly は、ビルドした結果のテストを走らせるだけの呼び出しかを返す。
func (x Xcodebuild) TestsOnly() bool {
	return slices.Equal(x.Actions, []string{"test-without-building"})
}

// BuildArguments は、テストを走らせずにビルドだけをする引数を返す。
func (x Xcodebuild) BuildArguments() []string {
	var args []string
	for i := 0; i < len(x.args); i++ {
		arg := x.args[i]
		name, _, joined := strings.Cut(arg, ":")
		switch {
		case slices.Contains(testOnlyOptions, name):
			if !joined {
				i++
			}
		case arg == "test" && !(i > 0 && slices.Contains(xcodebuildNameOptions, x.args[i-1])):
			args = append(args, "build-for-testing")
		default:
			args = append(args, arg)
		}
	}
	return args
}

// RemoteArguments は、BuildArgumentsを、手元の端末のない別のMacで走らせる形にして返す。
func (x Xcodebuild) RemoteArguments() []string {
	args := x.BuildArguments()
	if !strings.HasSuffix(x.Platform, " Simulator") {
		return args
	}
	for i := 1; i < len(args); i++ {
		if args[i-1] == "-destination" {
			args[i] = "generic/platform=" + x.Platform
		}
	}
	if !slices.ContainsFunc(args, func(arg string) bool { return strings.HasPrefix(arg, "ARCHS=") }) {
		// 端末を指定しないビルドは、すべてのアーキテクチャをビルドする。
		args = append(args, "ARCHS=arm64")
	}
	return args
}

// TestArguments は、ビルドした結果のテストだけを走らせる引数を返す。
func (x Xcodebuild) TestArguments() []string {
	var args []string
	for i, arg := range x.args {
		named := i > 0 && slices.Contains(xcodebuildNameOptions, x.args[i-1])
		switch {
		case arg == "test" && !named:
			args = append(args, "test-without-building")
		case slices.Contains(xcodebuildActions, arg) && !named:
		default:
			args = append(args, arg)
		}
	}
	return args
}

// BuildsTests は、テストもビルドするかを返す。
func (x Xcodebuild) BuildsTests() bool { return x.Has("test") || x.Has("build-for-testing") }

// Files は、ビルドが書き出すファイルと、ビルドの結果のパスを返す。
func (x Xcodebuild) Files() (output, products []string) {
	directory := filepath.Join(x.DerivedData, "Build/Products")
	suffix, known := platformSuffixes[x.Platform]
	if !known {
		suffix = "*"
	}
	if x.BuildsTests() {
		output = []string{filepath.Join(directory, "*.xctestrun")}
	}
	return output, []string{filepath.Join(directory, x.configuration+suffix, "*")}
}
