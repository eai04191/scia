package remotejob

import (
	"os"
	"os/exec"
	"regexp"
	"scia.tools/internal/tool"
	"strings"
)

// コードが環境変数を名前で読む書き方と、それを探すファイル。Makefileの変数の値は、環境変数からも決まる
var readers = []struct{ pattern, files string }{
	{`(environment\[|getenv\()"[A-Za-z_][A-Za-z0-9_]*"`, "*.swift"},
	{`\$\([A-Za-z_][A-Za-z0-9_]*\)`, ":(top)Makefile"},
}

var (
	variableName = regexp.MustCompile(`([A-Za-z_][A-Za-z0-9_]*)"?\)?$`)
	// どのMacにもあり、値がそのMacのものでないと困る環境変数
	machineVariables = []string{"CURDIR", "DEVELOPER_DIR", "HOME", "LANG", "LOGNAME", "MAKE", "MAKEFLAGS", "OLDPWD", "PATH", "PWD", "SHELL", "SHLVL", "SSH_AUTH_SOCK", "TERM", "TMPDIR", "USER"}
)

// Environment は、今設定されている環境変数のうち、別のMacでも同じ値で走らせるものを返す。gitの見る中身のコードが名前で読むものと、xcodebuildがテストに渡すもの。
// 全部を渡すと、このMacにしかない場所を指す値や、トークンまで届く。
func Environment(git func(args ...string) *exec.Cmd) ([]string, error) {
	names := map[string]bool{}
	for _, reader := range readers {
		data, err := git("grep", "--untracked", "-hoE", reader.pattern, "--", reader.files).Output()
		if err != nil && tool.Code(err) != 1 {
			return nil, err
		}
		for _, line := range strings.Split(string(data), "\n") {
			if m := variableName.FindStringSubmatch(line); m != nil {
				names[m[1]] = true
			}
		}
	}
	for _, name := range machineVariables {
		delete(names, name)
	}
	var values []string
	for _, value := range os.Environ() {
		name, _, _ := strings.Cut(value, "=")
		if names[name] || strings.HasPrefix(name, "TEST_RUNNER_") {
			values = append(values, value)
		}
	}
	return values, nil
}

// MergedOutput は、標準出力と標準エラー出力が同じ場所を指しているかを返す。
func MergedOutput() bool {
	stdout, err := os.Stdout.Stat()
	if err != nil {
		return false
	}
	stderr, err := os.Stderr.Stat()
	return err == nil && os.SameFile(stdout, stderr)
}
