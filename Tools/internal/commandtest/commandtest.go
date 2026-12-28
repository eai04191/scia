// Package commandtest は、Toolsのコマンドをビルドして走らせるテストが使うもの。
package commandtest

import (
	"errors"
	"io/fs"
	"path/filepath"
	"runtime"
	"sync"
	"testing"
)

// OpenSources は、Toolsのソースのフォルダーを開く。
//
// go testはテストの実行ファイルと、テストが開いたフォルダーの中が変わらなければ、前の結果を使い回す。テストがビルドしたコマンドは見ないので、開いておかないと、コマンドだけを変えても走り直さない。TestMainで開いたものは数えないので、テストの中で呼ぶ。
func OpenSources(t testing.TB) {
	t.Helper()
	if err := open(); err != nil {
		t.Fatal(err)
	}
}

var open = sync.OnceValue(func() error {
	_, file, _, _ := runtime.Caller(0)
	internal := filepath.Dir(filepath.Dir(file))
	visit := func(_ string, _ fs.DirEntry, err error) error { return err }
	return errors.Join(filepath.WalkDir(internal, visit), filepath.WalkDir(filepath.Join(internal, "../cmd"), visit))
})
