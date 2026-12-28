// Package symbols は、別のMacでビルドしたアプリを、このMacのlldbで調べられるようにする。
// アプリの中のデバッグ情報は、別のMacの作業コピーにあるオブジェクトファイルの場所しか持たず、そのファイルは次のビルドで上書きされる。Swiftの式を評価するのに要るモジュールも、別のMacのコンパイルキャッシュか作業コピーにしかない。
package symbols

import (
	"crypto/sha256"
	"debug/macho"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/tool"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	// 別のMacに残すアプリの数。1つで140MBほど使う
	keptOnTheOtherMac = 10
	// 手元に残す数。1つで400MBほど使う
	keptHere = 2
	// 手元で、受け取ったものを置くフォルダー
	received = "DerivedData/symbols"
	// 受け取ったものの中で、コンパイルキャッシュから取り出したモジュールを置くフォルダー
	cachedModules = "modules"
	// 受け取ったものの中で、ビルドのときにオブジェクトファイルの隣にできたモジュールを置くフォルダー
	builtModules = "built-modules"
)

// 残し終えるのを待つ時間。1つのアプリで、長くて6秒ほどかかる
var keepLimit = time.Minute

// コンパイルのキャッシュのフォルダーの中で、コンパイラーが結果を置くフォルダーの名前。
const cacheName = "builtin"

// store は、別のMacで、デバッグ情報を残すフォルダー。
func store() (home, directory string, err error) {
	home, err = os.UserHomeDir()
	return home, filepath.Join(home, "scia/symbols"), err
}

// binary は、デバッグ情報を持つ、アプリの中の実行ファイル。
type binary struct {
	path string
	// どのビルドのデバッグ情報かを見分ける名前
	build string
	// ビルドした場所にあるオブジェクトファイル。デバッグ情報はここにある
	objects []string
}

func readBinary(path string) (binary, error) {
	b := binary{path: path}
	file, err := macho.Open(path)
	if err != nil {
		return b, err
	}
	defer file.Close()
	const loadUUID, stabObject = 0x1b, 0x66
	uuid := ""
	for _, load := range file.Loads {
		if raw := load.Raw(); len(raw) >= 24 && file.ByteOrder.Uint32(raw) == loadUUID {
			uuid = strings.ToUpper(fmt.Sprintf("%x-%x-%x-%x-%x", raw[8:12], raw[12:14], raw[14:16], raw[16:18], raw[18:24]))
		}
	}
	if file.Symtab != nil {
		for _, symbol := range file.Symtab.Syms {
			if symbol.Type == stabObject && symbol.Name != "" {
				b.objects = append(b.objects, symbol.Name)
			}
		}
	}
	if uuid == "" {
		return b, fmt.Errorf("UUIDがない: %s", path)
	}
	// コードが同じで行だけがずれたビルドでは、UUIDが変わらない。アプリのInfo.plistには、ビルドした日時が入っている。
	app, inside, _ := strings.Cut(path, ".app/")
	contents := app + ".app"
	if strings.HasPrefix(inside, "Contents/") {
		contents = filepath.Join(contents, "Contents")
	}
	info, err := os.ReadFile(filepath.Join(contents, "Info.plist"))
	if err != nil {
		return b, err
	}
	b.build = fmt.Sprintf("%s-%.4x", uuid, sha256.Sum256(info))
	return b, nil
}

// binaryのbuildの形。前半はUUID
var buildName = regexp.MustCompile(`^([0-9A-F-]{36})-[0-9a-f]{8}$`)

// debugFile は、手元で、受け取ったものの中にbuildのデバッグ情報を置くパスを返す。lldbは、target.debug-file-search-pathsの下のこのパスをUUIDから求めて読む。dSYMのまま置くと、Spotlightの索引に入るまで見つけない。
func debugFile(build string) string {
	id := strings.ToLower(strings.ReplaceAll(buildName.FindStringSubmatch(build)[1], "-", ""))
	return filepath.Join(".build-id", id[:2], id[2:]+".debug")
}

// binaries は、アプリの中のfoldersにあるデバッグ用に分けられたコードと、そこで走るテストと、アプリのフレームワークのうち、ソースからビルドしたものを返す。テストもビルドすると、パッケージのコードは、アプリの本体からフレームワークに分かれる。
func binaries(app string, folders ...string) ([]binary, error) {
	var paths []string
	for _, folder := range folders {
		found, _ := filepath.Glob(filepath.Join(app, folder, "*.debug.dylib"))
		paths = append(paths, found...)
	}
	separate := len(paths)
	bundles := []string{"Frameworks/*.framework", "Contents/Frameworks/*.framework"}
	for _, folder := range folders {
		bundles = append(bundles, filepath.Join(folder, "PlugIns/*.xctest"))
	}
	for _, pattern := range bundles {
		found, _ := filepath.Glob(filepath.Join(app, pattern))
		for _, bundle := range found {
			paths = append(paths, filepath.Join(bundle, strings.TrimSuffix(filepath.Base(bundle), filepath.Ext(bundle))))
		}
	}
	var found []binary
	var errs []error
	for i, path := range paths {
		b, err := readBinary(path)
		if err != nil {
			errs = append(errs, err)
		} else if i < separate || len(b.objects) > 0 {
			found = append(found, b)
		}
	}
	return found, errors.Join(errs...)
}

// Reservation は、別のMacで、残すと決めたデバッグ情報。
type Reservation struct {
	directory string
	binaries  []binary
}

// Reserve は、ビルドしたアプリのデバッグ情報を、このあとKeepで残すことにする。残し終えるまで、Exportは待つ。
func Reserve(apps []string) (Reservation, error) {
	_, directory, err := store()
	if err != nil {
		return Reservation{}, err
	}
	r := Reservation{directory: directory}
	var errs []error
	for _, app := range apps {
		found, err := binaries(app, "", "PlugIns/*", "Contents/MacOS")
		errs = append(errs, err)
		for _, b := range found {
			r.binaries = append(r.binaries, b)
			errs = append(errs, os.RemoveAll(r.kept(b)), os.MkdirAll(r.partial(b), 0755))
		}
	}
	return r, errors.Join(errs...)
}
func (r Reservation) kept(b binary) string { return filepath.Join(r.directory, b.build+".dSYM") }

// partial は、残し終えるまでの置き場所。残しているプロセスが分かる名前にする。
func (r Reservation) partial(b binary) string {
	return filepath.Join(r.directory, partialPrefix(b.build)+strconv.Itoa(os.Getpid()))
}
func partialPrefix(build string) string { return "." + build + "-" }

// Keep は、Reserveで決めたデバッグ情報を、次のビルドで上書きされる前に残す。
func (r Reservation) Keep() error {
	if len(r.binaries) == 0 {
		return nil
	}
	errs := parallel(r.binaries, func(b binary) error {
		defer os.RemoveAll(r.partial(b))
		if out, err := exec.Command("xcrun", "dsymutil", "-o", r.partial(b), b.path).CombinedOutput(); err != nil {
			return fmt.Errorf("%w: %s", err, out)
		}
		if err := r.keepModules(b); err != nil {
			return err
		}
		return os.Rename(r.partial(b), r.kept(b))
	})
	return errors.Join(append(errs, keepNewest(r.directory, keptOnTheOtherMac, appOf))...)
}

// keepModules は、オブジェクトファイルの隣にあるモジュールを、デバッグ情報に添える。キャッシュを使うビルドでも要る。アプリの本体に入ったSciaCoreなどのモジュールは、dSYMの中でキャッシュのキーとファイル名の両方で指され、lldbはファイル名のほうで探す。
func (r Reservation) keepModules(b binary) error {
	to := filepath.Join(r.partial(b), builtModules)
	if err := os.MkdirAll(to, 0755); err != nil {
		return err
	}
	folders := make([]string, 0, len(b.objects))
	for _, object := range b.objects {
		folders = append(folders, filepath.Dir(object))
	}
	slices.Sort(folders)
	for _, folder := range slices.Compact(folders) {
		found, _ := filepath.Glob(filepath.Join(folder, "*.swiftmodule"))
		for _, module := range found {
			if err := tool.Run("cp", "-c", module, to); err != nil {
				return err
			}
		}
	}
	return nil
}

// debugInfo は、dSYMの中の、デバッグ情報のファイルを返す。
func debugInfo(kept string) (string, error) {
	found, err := filepath.Glob(filepath.Join(kept, "Contents/Resources/DWARF/*"))
	if err != nil || len(found) != 1 {
		return "", fmt.Errorf("error: デバッグ情報を読めません: %s", kept)
	}
	return found[0], nil
}

// beingKept は、buildのデバッグ情報を、まだ残している途中かを返す。
func beingKept(directory, build string) bool {
	entries, _ := os.ReadDir(directory)
	return slices.ContainsFunc(entries, func(e os.DirEntry) bool {
		suffix, found := strings.CutPrefix(e.Name(), partialPrefix(build))
		pid, err := strconv.Atoi(suffix)
		if !found || err != nil {
			return false
		}
		_, running := tool.FindProcess(pid)
		return running
	})
}

// 残したものと、残している途中のものの名前
var keptName = regexp.MustCompile(`^\.?[0-9A-F-]{36}-([0-9a-f]{8})(\.dSYM|-\d+)$`)

// appOf は、別のMacに残したものの名前から、どのアプリのものかを見分ける部分を返す。
func appOf(name string) string { return keptName.ReplaceAllString(name, "$1") }

// keepNewest は、directoryの項目を、新しいものから残す。groupが同じ値を返すものは、まとめて1つに数えて、countまで残す。
func keepNewest(directory string, count int, group func(name string) string) error {
	entries, err := os.ReadDir(directory)
	if err != nil {
		return err
	}
	modified := map[string]time.Time{}
	for _, e := range entries {
		if info, err := e.Info(); err == nil {
			modified[e.Name()] = info.ModTime()
		}
	}
	slices.SortFunc(entries, func(a, b os.DirEntry) int { return modified[b.Name()].Compare(modified[a.Name()]) })
	kept := map[string]bool{}
	for _, e := range entries {
		if len(kept) < count {
			kept[group(e.Name())] = true
		}
		if !kept[group(e.Name())] {
			err = errors.Join(err, os.RemoveAll(filepath.Join(directory, e.Name())))
		}
	}
	return err
}

// Export は、別のMacで、binaryのbuildで選んだデバッグ情報とモジュールを、手元に返すフォルダーにまとめて書き出す（Tools/run app-symbols <build>...）。1つ目のbuildをフォルダーの名前にする。残っていないものがあれば、残っている分だけを書き出す。
func Export(builds []string) error {
	if len(builds) == 0 || slices.ContainsFunc(builds, func(build string) bool { return !buildName.MatchString(build) }) {
		return errors.New("使い方: Tools/run app-symbols <Tools/run lldbが渡す名前>...")
	}
	home, directory, err := store()
	if err != nil {
		return err
	}
	// 別のMacで走らせられないと、test-dispatchはこのMacで走らせる。~/sciaは、別のMacでworkerを置くフォルダー。
	if _, err := os.Stat(filepath.Dir(directory)); err != nil {
		return errors.New("error: アプリのデバッグ情報は別のMacにあるので、このMacで走らせても受け取れません。別のMacで走らせられるようになったら、もう一度始めてください")
	}
	unfinished := func(build string) bool { return beingKept(directory, build) }
	for deadline := time.Now().Add(keepLimit); slices.ContainsFunc(builds, unfinished); time.Sleep(100 * time.Millisecond) {
		if time.Now().After(deadline) {
			return errors.New("error: 別のMacが、このアプリのデバッグ情報をまだ残し終えていません。少し待ってから、もう一度始めてください")
		}
	}
	kept := slices.DeleteFunc(slices.Clone(builds), func(build string) bool {
		_, err := os.Stat(filepath.Join(directory, build+".dSYM"))
		return err != nil
	})
	if len(kept) == 0 {
		return errors.New("error: このアプリのデバッグ情報は、別のMacに残っていません。ビルドし直して入れると使えます")
	}
	// 前に返した分は、もう手元に届いている。残すと、作業コピーのビルドの結果の上限を早く超えて、次のビルドが最初からになる。
	if err := os.RemoveAll(tool.Path(received)); err != nil {
		return err
	}
	to := tool.Path(received, builds[0])
	var debugs []string
	for _, build := range kept {
		path := filepath.Join(directory, build+".dSYM")
		from, err := debugInfo(path)
		if err != nil {
			return err
		}
		debug := filepath.Join(to, debugFile(build))
		if err := os.MkdirAll(filepath.Dir(debug), 0755); err != nil {
			return err
		}
		if err := tool.Run("cp", "-c", from, debug); err != nil {
			return err
		}
		if err := tool.Run("cp", "-cR", filepath.Join(path, builtModules), to); err != nil {
			return err
		}
		debugs = append(debugs, from)
	}
	if err := exportModules(debugs, filepath.Join(home, "scia/cache", cacheName), filepath.Join(to, cachedModules)); err != nil {
		// モジュールがなくても、行のブレークポイントと変数の表示は使える。
		fmt.Fprintf(os.Stderr, "Swiftの式は使えません: %v\n", err)
	}
	return nil
}

var objectID = regexp.MustCompile(`llvmcas://[0-9a-f]{64}`)

// exportModules は、デバッグ情報が指すモジュールと、その読み込みに要るものだけを、コンパイルのキャッシュfromから取り出す。キャッシュを使わないビルドには、取り出すものがない。キャッシュの全部は3GBを超える。
func exportModules(debugs []string, from, to string) error {
	found, err := exec.Command("xcrun", "--find", "llvm-cas").Output()
	if err != nil {
		return err
	}
	program := strings.TrimSpace(string(found))
	cas := func(args ...string) (string, error) {
		out, err := exec.Command(program, args...).Output()
		return string(out), err
	}
	ids := func(args ...string) []string {
		out, _ := cas(append([]string{"--cas", from}, args...)...)
		return objectID.FindAllString(out, -1)
	}
	var pending []string
	for _, debug := range debugs {
		data, err := os.ReadFile(debug)
		if err != nil {
			return err
		}
		pending = append(pending, objectID.FindAllString(string(data), -1)...)
	}
	if len(pending) == 0 {
		return nil
	}

	var mutex sync.Mutex
	// 取り出すものと、コンパイルのキーに対する結果
	needed, results := map[string]bool{}, map[string]string{}
	// followは、idがコンパイルのキーなら、その結果と、コンパイルで使ったものを返す。
	follow := func(id string) []string {
		out := ids("--get-cache-result", id)
		if len(out) == 0 || out[len(out)-1] == id {
			return nil
		}
		result := out[len(out)-1]
		mutex.Lock()
		results[id] = result
		mutex.Unlock()
		parts := ids("--ls-node-refs", result)
		// キーは、コンパイラーに渡した引数のツリー。引数の中で、使ったモジュールを指している。
		for _, tree := range ids("--ls-node-refs", id) {
			parts = append(parts, ids("--ls-node-refs", tree)...)
		}
		used := []string{result}
		for _, part := range parts {
			used = append(used, ids("--cat-node-data", part)...)
		}
		return used
	}
	for len(pending) > 0 {
		var added []string
		for _, id := range pending {
			if !needed[id] {
				needed[id] = true
				added = append(added, id)
			}
		}
		pending = nil
		parallel(added, func(id string) error {
			used := follow(id)
			mutex.Lock()
			defer mutex.Unlock()
			pending = append(pending, used...)
			return nil
		})
	}
	if len(results) == 0 {
		return errors.New("このアプリのモジュールは、別のMacのキャッシュに残っていません。ビルドし直して入れると使えます")
	}

	all := make([]string, 0, len(needed))
	for id := range needed {
		all = append(all, id)
	}
	present := make([]string, 0, len(all))
	parallel(all, func(id string) error {
		if _, err := cas("--cas", from, "--validate-object", id); err == nil {
			mutex.Lock()
			defer mutex.Unlock()
			present = append(present, id)
		}
		return nil
	})
	if _, err := cas(append([]string{"--cas", to, "--upstream-cas", from, "--import"}, present...)...); err != nil {
		return fmt.Errorf("モジュールを取り出せません: %w", err)
	}
	for key, result := range results {
		if _, err := cas("--cas", to, "--put-cache-key", key, result); err != nil {
			return fmt.Errorf("モジュールを取り出せません: %w", err)
		}
	}
	return nil
}

// parallel は、doを8つずつ並べて走らせ、起きたエラーを返す。
func parallel[T any](items []T, do func(T) error) []error {
	var group sync.WaitGroup
	errs := make([]error, len(items))
	turns := make(chan struct{}, 8)
	for i, item := range items {
		turns <- struct{}{}
		group.Go(func() {
			defer func() { <-turns }()
			errs[i] = do(item)
		})
	}
	group.Wait()
	return errs
}
