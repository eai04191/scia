package symbols

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"scia.tools/internal/tool"
	"slices"
	"strconv"
	"strings"
)

// 今の作業ツリーでビルドしたアプリの置き場
const builtApp = "DerivedData/Build/Products/Debug-iphonesimulator/Scia.app"

var (
	// CかObjective-Cとして評価する式は、アプリの中の情報だけで足りる。
	plainExpression = regexp.MustCompile(`^(e|expr|expression|po|p|call)\s(.*\s)?(-l\s*|--language[= ])(objc|objective-c|c)(\+\+)?(\s|$)`)
	// アプリの中身を読まないコマンド
	plainCommand = regexp.MustCompile(`^(#.*|detach|q|quit|exit|c|continue|process|settings|log|script|version|)(\s|$)`)
)

// commands は、lldbの引数から、-oや-sで渡されたコマンドを返す。対話で使うときは、何を打つかが分からないのでfalseを返す。
func commands(args []string) ([]string, bool) {
	var found []string
	batch := false
	for i, arg := range args {
		value := ""
		if i+1 < len(args) {
			value = args[i+1]
		}
		switch arg {
		case "-b", "--batch":
			batch = true
		case "-o", "-O", "-k", "--one-line", "--one-line-before-file", "--one-line-on-crash":
			found = append(found, value)
		case "-s", "-S", "-K", "--source", "--source-before-file", "--source-on-crash":
			data, err := os.ReadFile(value)
			if err != nil {
				return nil, false
			}
			found = append(found, strings.Split(string(data), "\n")...)
		}
	}
	return found, batch
}

// needed は、デバッグ情報がないと使えないことがある呼び出しかを返す。
func needed(args []string) bool {
	found, known := commands(args)
	return !known || slices.ContainsFunc(found, func(command string) bool {
		command = strings.TrimSpace(command)
		return !plainCommand.MatchString(command) && !plainExpression.MatchString(command)
	})
}

// program は、lldbで調べる実行ファイルのあるフォルダーを返す。
func program(args []string) string {
	for i, arg := range args {
		value, joined := strings.CutPrefix(arg, "-p")
		if arg == "--attach-pid" || arg == "-p" {
			if i+1 == len(args) {
				break
			}
			value, joined = args[i+1], true
		}
		if pid, err := strconv.Atoi(value); joined && err == nil {
			if path, _, err := tool.Arguments(pid); err == nil {
				return filepath.Dir(path)
			}
		}
	}
	return tool.Path(builtApp)
}

// LLDB は、ビルドのときに置き換えたソースのパスを戻し、別のMacでビルドしたアプリならデバッグ情報も読ませる設定で、lldbを起動する。
func LLDB(args []string) error {
	root := tool.Root()
	mapping := "/^wt " + quote(root)
	packages, err := filepath.Glob(filepath.Join(root, "Packages", "*"))
	if err != nil {
		return err
	}
	for _, p := range packages {
		info, err := os.Stat(p)
		if err != nil {
			return err
		}
		if info.IsDir() {
			mapping += " /^src " + quote(p)
		}
	}
	settings, err := load(args)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
	}
	command := []string{"lldb"}
	for _, setting := range append([]string{"settings set target.source-map " + mapping}, settings...) {
		command = append(command, "-O", setting)
	}
	return tool.Exec("xcrun", append(command, args...)...)
}

// load は、lldbで調べるアプリが別のMacでビルドしたものなら、デバッグ情報を受け取り、それを読ませるための、lldbの設定のコマンドを返す。
func load(args []string) ([]string, error) {
	if !needed(args) {
		return nil, nil
	}
	app, folder, _ := strings.Cut(program(args)+"/", ".app/")
	code, unreadable := binaries(app+".app", folder)
	if len(code) == 0 {
		return nil, unreadable
	}
	own := code[0]
	if len(own.objects) == 0 {
		return nil, nil
	}
	if _, err := os.Stat(own.objects[0]); err == nil {
		return nil, nil
	}
	directory := tool.Path(received, own.build)
	if _, err := os.Stat(directory); err != nil {
		if err := os.MkdirAll(tool.Path(received), 0755); err != nil {
			return nil, err
		}
		if err := keepNewest(tool.Path(received), keptHere-1, func(name string) string { return name }); err != nil {
			return nil, err
		}
		receive := []string{"test-dispatch", "remote", "--root", tool.Root(), "--output", directory, "--", "Tools/run", "app-symbols"}
		for _, b := range code {
			receive = append(receive, b.build)
		}
		if err := tool.Run(tool.Path("Tools/run"), receive...); err != nil {
			return nil, fmt.Errorf("アプリのデバッグ情報を受け取れないので、行のブレークポイント、変数の表示、Swiftの式は使えません: %w", err)
		}
	}
	settings := []string{"settings set target.debug-file-search-paths " + quote(directory)}
	// コンパイルキャッシュを使わないビルドのデバッグ情報は、ソースのパスを置き換えていない。
	if copied, _, found := strings.Cut(own.objects[0], "/DerivedData/"); found {
		settings = append(settings, "settings append target.source-map "+quote(copied)+" "+quote(tool.Root()))
	}
	for folder, setting := range map[string]string{cachedModules: "symbols.cas-path", builtModules: "target.swift-module-search-paths"} {
		if _, err := os.Stat(filepath.Join(directory, folder)); err == nil {
			settings = append(settings, "settings set "+setting+" "+quote(filepath.Join(directory, folder)))
		}
	}
	var missing []string
	for _, b := range code {
		if _, err := os.Stat(filepath.Join(directory, debugFile(b.build))); err != nil {
			missing = append(missing, filepath.Base(b.path))
		}
	}
	if len(missing) == 0 {
		return settings, unreadable
	}
	return settings, errors.Join(unreadable, fmt.Errorf("一部のデバッグ情報が別のMacに残っていないので、次のコードの行のブレークポイント、変数の表示、Swiftの式は使えません。ビルドし直して入れると使えます: %s", strings.Join(missing, "、")))
}

func quote(value string) string {
	return `"` + strings.NewReplacer(`\`, `\\`, `"`, `\"`).Replace(value) + `"`
}
