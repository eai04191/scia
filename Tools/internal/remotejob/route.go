package remotejob

import (
	"encoding/json"
	"os"
	"path/filepath"
	"time"
)

// RouteVariable は、Routeを渡す環境変数の名前。
const RouteVariable = "SCIA_BUILD_ROUTE"

// Route は、手元で走らせているコマンドの中のxcodebuildに、入口が渡すもの。
type Route struct {
	// PATHの先頭に足した、代わりのxcodebuildを置いたフォルダー
	Directory string `json:"directory"`
	// 差し替えるコマンドを置いた、Sciaの共有の.gitの中のフォルダー
	Home string `json:"home"`
	// 送る範囲。空なら、xcodebuildが走る場所から決める
	Root string `json:"root,omitempty"`
	// 一緒に送るもの。Contentsがあれば、Rootから見たパス
	Include []string `json:"include,omitempty"`
	// どのコンパイルにも送る中身。なければ、コンパイルのたびに、そのときの中身を送る
	*Contents
}

// Contents は、頼まれたときの中身。
type Contents struct {
	Requested time.Time `json:"requested"`
	Tree      string    `json:"tree"`
	Branch    string    `json:"branch,omitempty"`
	Commit    string    `json:"commit,omitempty"`
	Foreign   bool      `json:"foreign,omitempty"`
	// 中身を置いた使い捨てのリポジトリのあるフォルダー。Rootがgitの作業ツリーなら空
	Temporary string `json:"temporary,omitempty"`
	// 一緒に送るものを固めたファイル
	Files string `json:"files,omitempty"`
}

// CurrentRoute は、このプロセスが、入口の走らせているコマンドの中にいれば、渡されたものを返す。
func CurrentRoute() (Route, bool, error) {
	var r Route
	value := os.Getenv(RouteVariable)
	if value == "" {
		return r, false, nil
	}
	err := json.Unmarshal([]byte(value), &r)
	return r, err == nil, err
}

// Included は、一緒に送るもののパスを返す。
func (r Route) Included() []string {
	if r.Contents == nil {
		return r.Include
	}
	included := make([]string, 0, len(r.Include))
	for _, path := range r.Include {
		included = append(included, filepath.Join(r.Root, path))
	}
	return included
}
func (r Route) compiledHere() string { return filepath.Join(r.Directory, "compiled-here") }

// CompileHere は、今の作業ツリーをこのMacでコンパイルすることを、同じコマンドの中のほかのプロセスに伝える。
func (r Route) CompileHere() error { return os.WriteFile(r.compiledHere(), nil, 0644) }

// CompiledTree は、コンパイルする中身が決まっていれば、そのtreeを返す。今の作業ツリーをコンパイルするコマンドでは、空を返す。
func (r Route) CompiledTree() string {
	if r.Contents == nil {
		return ""
	}
	if _, err := os.Stat(r.compiledHere()); err == nil {
		return ""
	}
	return r.Contents.Tree
}

// BuiltApp は、derivedDataの中で、シミュレーター向けにビルドしたアプリの場所。
func BuiltApp(derivedData string) string {
	return filepath.Join(derivedData, "Build/Products/Debug-iphonesimulator/Scia.app")
}

// HasApp は、derivedDataのアプリが、頼まれたビルドのもののままかを返す。入口は、ビルドの結果の更新日時を、頼まれた時刻にする。走らせている間に、あとに頼んだものが届くと替わる。
func (r Route) HasApp(derivedData string) bool {
	if r.Contents == nil {
		return true
	}
	info, err := os.Stat(BuiltApp(derivedData))
	return err == nil && info.ModTime().Equal(r.Contents.Requested)
}
