// Package agentshim は、PATHの先頭に置いて、swiftやmakeの代わりに起動されるコマンド。コンパイルしない呼び出しは、本物にそのまま渡す。
package agentshim

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/buildcommand"
	"scia.tools/internal/localrun"
	"slices"
	"syscall"
)

// 差し替えるコマンドのフォルダーの名前。隣に、頼む相手を置く。
// 証明つきのレビューのsandboxの中では、外で依頼を待つ処理（test-dispatch serve）のソケット。agentのシェルでは、入口の実行ファイル。
const (
	CommandsName = "bin"
	SocketName   = "dispatch.sock"
	EntryName    = "test-dispatch"
)

func Run(args []string) error {
	self, err := os.Executable()
	if err != nil {
		return err
	}
	name, directory := filepath.Base(os.Args[0]), filepath.Dir(self)
	if name == localrun.Mode {
		return localrun.Watch(args)
	}
	home := filepath.Dir(directory)
	real, err := realCommand(name, directory)
	if err != nil {
		return err
	}
	// makeは、自分の名前を$(MAKE)にして、中のmakeを起動する。本物のパスを渡すと、中のmakeは差し替えたものを通らない。
	pass := func() error { return syscall.Exec(real, append([]string{real}, args...), os.Environ()) }
	if name == "make" {
		current, err := os.Getwd()
		if err != nil {
			return err
		}
		if !slices.ContainsFunc(buildcommand.ParseMake(args).Places(current), func(place buildcommand.Place) bool { return place != buildcommand.Plain }) {
			return pass()
		}
		entry := filepath.Join(home, EntryName)
		return syscall.Exec(entry, append([]string{entry, "make"}, args...), os.Environ())
	}
	target, rest := buildcommand.Resolve(name, args)
	if !exists(filepath.Join(directory, target)) || !buildcommand.Compiles(target, rest) {
		return pass()
	}
	command := append([]string{target}, rest...)
	if socket := filepath.Join(home, SocketName); exists(socket) {
		return ask(socket, command, exec.Command(real, args...))
	}
	return refuse(filepath.Join(home, EntryName), command)
}
func exists(path string) bool { _, err := os.Stat(path); return err == nil }

// realCommand は、差し替えたものの次に見つかる、同じ名前のコマンドを返す。
func realCommand(name, directory string) (string, error) {
	for _, dir := range pathWithout(directory) {
		path := filepath.Join(dir, name)
		if info, err := os.Stat(path); err == nil && !info.IsDir() && info.Mode()&0111 != 0 {
			return path, nil
		}
	}
	return "", fmt.Errorf("error: %sが見つかりません", name)
}

// pathWithout は、PATHのフォルダーから、directoryと同じものを除いて返す。
func pathWithout(directory string) []string {
	var dirs []string
	own, err := os.Stat(directory)
	for _, dir := range filepath.SplitList(os.Getenv("PATH")) {
		if info, statErr := os.Stat(dir); err == nil && statErr == nil && os.SameFile(info, own) {
			continue
		}
		dirs = append(dirs, dir)
	}
	return dirs
}
