package symbols

import (
	"bytes"
	"crypto/sha256"
	"debug/macho"
	encoding "encoding/binary"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"
)

// 別のMacで走るTools/run app-symbolsの代わりに、このテストの実行ファイルを起動する。
func TestMain(m *testing.M) {
	if len(os.Args) > 1 && os.Args[1] == "app-symbols" {
		tool.Main(func(args []string) error { return Export(args[1:]) })
		return
	}
	os.Exit(m.Run())
}

func TestSymbolsAreReceivedOnlyWhenTheyMayBeRead(t *testing.T) {
	file := filepath.Join(t.TempDir(), "commands")
	if err := os.WriteFile(file, []byte("# 触れたものを受けているビュー\nexpr -l objc -O -- [UIApplication sharedApplication]\n\ndetach\n"), 0644); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		args []string
		want bool
	}{
		{[]string{"-p", "1"}, true},
		{[]string{"-p", "1", "-o", "detach"}, true},
		{[]string{"-p", "1", "--batch", "-s", file}, false},
		{[]string{"-p", "1", "--batch", "-s", file, "-o", "bt"}, true},
		{[]string{"-p", "1", "--batch", "-s", file + "-missing"}, true},
		{[]string{"-b", "-o", "expression --language=objc++ -- 1", "-o", "quit"}, false},
		{[]string{"-b", "-o", "expr -l swift -- self"}, true},
		{[]string{"-b", "-o", "po self"}, true},
		{[]string{"-b", "-o", "b Scene.swift:3"}, true},
	} {
		if got := needed(tc.args); got != tc.want {
			t.Errorf("%q: %v", tc.args, got)
		}
	}
}

// otherMac は、別のMacのホームを用意して返す。dsymutilの代わりは、調べた実行ファイルのパスを書く。
func otherMac(t *testing.T) string {
	t.Helper()
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("SCIA_TOOLS_ROOT", home)
	t.Setenv("PATH", home+":"+os.Getenv("PATH"))
	fake := `#!/bin/sh
[ "$1" = dsymutil ] || exec /usr/bin/xcrun "$@"
mkdir -p "$3/Contents/Resources/DWARF" && printf '%s' "$4" > "$3/Contents/Resources/DWARF/Scia"
`
	if err := os.WriteFile(filepath.Join(home, "xcrun"), []byte(fake), 0755); err != nil {
		t.Fatal(err)
	}
	return home
}

func write(t *testing.T, path, contents string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(contents), 0644); err != nil {
		t.Fatal(err)
	}
}

// writeCode は、UUIDがidで、オブジェクトファイルobjectsを指す実行ファイルを書く。
func writeCode(t *testing.T, path string, id byte, objects ...string) {
	t.Helper()
	const header, command = 32, 24
	var symbols, data bytes.Buffer
	put := func(to *bytes.Buffer, part any) {
		if err := encoding.Write(to, encoding.LittleEndian, part); err != nil {
			t.Fatal(err)
		}
	}
	names := []byte{0}
	for _, object := range objects {
		put(&symbols, macho.Nlist64{Name: uint32(len(names)), Type: 0x66})
		names = append(append(names, object...), 0)
	}
	for _, part := range []any{
		macho.FileHeader{Magic: macho.Magic64, Cpu: macho.CpuArm64, Type: macho.TypeDylib, Ncmd: 2, Cmdsz: 2 * command}, uint32(0),
		[]uint32{0x1b, command}, bytes.Repeat([]byte{id}, 16),
		macho.SymtabCmd{Cmd: macho.LoadCmdSymtab, Len: command, Symoff: header + 2*command, Nsyms: uint32(len(objects)), Stroff: header + 2*command + uint32(symbols.Len()), Strsize: uint32(len(names))},
		symbols.Bytes(), names,
	} {
		put(&data, part)
	}
	write(t, path, data.String())
}

// builtAt は、dateにビルドしたアプリと、その中のコードcodeのパスを返す。コードの中身はどれも同じ。
func builtAt(t *testing.T, date, info, code string) (string, string) {
	t.Helper()
	app := filepath.Join(t.TempDir(), "Scia.app")
	write(t, filepath.Join(app, info), date)
	writeCode(t, filepath.Join(app, code), 1, "/Users/runner/scia/tree-1/DerivedData/A.o")
	return app, filepath.Join(app, code)
}

func TestBuildsWithTheSameCodeKeepTheirOwnSymbols(t *testing.T) {
	home := otherMac(t)
	var built []string
	for _, tc := range [][3]string{{"1", "Info.plist", "Scia.debug.dylib"}, {"2", "Info.plist", "Scia.debug.dylib"}, {"3", "Contents/Info.plist", "Contents/MacOS/Scia.debug.dylib"}} {
		app, code := builtAt(t, tc[0], tc[1], tc[2])
		reserved, err := Reserve([]string{app})
		if err = errors.Join(err, reserved.Keep()); err != nil {
			t.Fatal(err)
		}
		built = append(built, code)
	}
	for _, code := range built {
		b, err := readBinary(code)
		if err = errors.Join(err, Export([]string{b.build})); err != nil {
			t.Fatal(err)
		}
		if data, err := os.ReadFile(filepath.Join(home, received, b.build, debugFile(b.build))); string(data) != b.path {
			t.Errorf("%s: %s %v", b.path, data, err)
		}
		if entries, err := os.ReadDir(filepath.Join(home, received)); len(entries) != 1 {
			t.Errorf("別のMacの作業コピーに、前に返した分が残っている: %v %v", entries, err)
		}
	}
}

// keep は、デバッグ情報がdebugのコードを別のMacに残し、手元に返すフォルダーを返す。
func keep(t *testing.T, home, debug string, objects ...string) string {
	t.Helper()
	b := binary{path: debug, build: fmt.Sprintf("%036d-%.4x", 0, sha256.Sum256([]byte(debug))), objects: objects}
	r := Reservation{directory: filepath.Join(home, "scia/symbols"), binaries: []binary{b}}
	if err := errors.Join(os.MkdirAll(r.partial(b), 0755), r.Keep()); err != nil {
		t.Fatal(err)
	}
	return filepath.Join(home, received, b.build)
}

// オブジェクトファイルの隣にあるモジュールは、次のビルドで上書きされる。
func TestModulesNextToTheObjectsAreKept(t *testing.T) {
	home := otherMac(t)
	objects := t.TempDir()
	module := filepath.Join(objects, "SciaCore.swiftmodule")
	for _, debug := range []string{"uncached", "llvmcas://" + strings.Repeat("0", 64)} {
		write(t, module, debug)
		folder := keep(t, home, debug, filepath.Join(objects, "A.o"), filepath.Join(objects, "B.o"))
		write(t, module, "次のビルド")
		if err := Export([]string{filepath.Base(folder)}); err != nil {
			t.Fatal(err)
		}
		if data, err := os.ReadFile(filepath.Join(folder, builtModules, "SciaCore.swiftmodule")); string(data) != debug {
			t.Errorf("%s: %s %v", debug, data, err)
		}
	}
}

// ほかのモジュールを通して使うモジュールも、ヘッダーまでそろっていないと、lldbは読み込めない。
func TestModulesUsedThroughOtherModulesAreExported(t *testing.T) {
	home := otherMac(t)
	cache, contents := filepath.Join(home, "scia/cache", cacheName), filepath.Join(t.TempDir(), "contents")
	cas := func(path string, args ...string) string {
		t.Helper()
		out, err := exec.Command("xcrun", append([]string{"llvm-cas", "--cas", path}, args...)...).Output()
		if err != nil {
			t.Fatalf("%q: %v", args, err)
		}
		return strings.TrimSpace(string(out))
	}
	node := func(data string, refs ...string) string {
		t.Helper()
		write(t, contents, data)
		return cas(cache, append([]string{"--make-node", "--data", contents}, refs...)...)
	}
	if err := os.MkdirAll(cache, 0755); err != nil {
		t.Fatal(err)
	}
	// compileは、argumentsを渡してmoduleができたコンパイルを、キャッシュに入れる。
	compile := func(arguments, module string) string {
		t.Helper()
		key := node("", node("", node(arguments)))
		cas(cache, "--put-cache-key", key, node("", node(module)))
		return key
	}
	headers := node("headers")
	key := compile("-clang-include-tree-root\x00"+headers, "")
	for _, name := range []string{"AVFoundation", "SciaCore"} {
		key = compile("-module-name\x00"+name, key)
	}
	folder := keep(t, home, key)
	if err := Export([]string{filepath.Base(folder)}); err != nil {
		t.Fatal(err)
	}
	cas(filepath.Join(folder, cachedModules), "--validate-object", headers)
}

// onThisMac は、手元のMacに切り替える。別のMacへの依頼を、homeを別のMacのホームにして走らせ、できたものをhereの同じ場所に置く。
func onThisMac(t *testing.T, home, here string) {
	t.Helper()
	test, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	// test-dispatch remote --root <here> --output <フォルダー> -- Tools/run app-symbols <build>...
	write(t, filepath.Join(here, "Tools/run"), `#!/bin/sh
echo "$*" >> "$4/requests"
root=$4 output=$6 copied="$FIXTURE_HOME/scia/quick-1"
shift 8
HOME="$FIXTURE_HOME" SCIA_TOOLS_ROOT="$copied" "$FIXTURE_TEST" "$@" && cp -R "$copied${output#"$root"}" "$output"
`)
	if err := os.Chmod(filepath.Join(here, "Tools/run"), 0755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("FIXTURE_HOME", home)
	t.Setenv("FIXTURE_TEST", test)
	t.Setenv("HOME", here)
	t.Setenv("SCIA_TOOLS_ROOT", here)
}

// launch は、pathに置いた実行ファイルを起動し、終わるまで動かしておく。
func launch(t *testing.T, path string) string {
	t.Helper()
	if out, err := exec.Command("cp", "/bin/sleep", path).CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	cmd := exec.Command(path, "60")
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
	})
	return strconv.Itoa(cmd.Process.Pid)
}

// テストもビルドすると、パッケージのコードは、アプリの本体から分けてフレームワークに入る。テストは、アプリの中に入って、アプリのプロセスで走る。
func TestCodeInFrameworksIsDebuggedWithTheApp(t *testing.T) {
	for _, tc := range []struct{ name, info, directory, frameworks string }{
		{"app", "Info.plist", "", "Frameworks"},
		{"extension", "Info.plist", "PlugIns/Share.appex", "Frameworks"},
		{"Mac app", "Contents/Info.plist", "Contents/MacOS", "Contents/Frameworks"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			other, here := otherMac(t), t.TempDir()
			app := filepath.Join(here, "Scia.app")
			write(t, filepath.Join(app, tc.info), "date")
			compile := func(path string, id byte, module string) binary {
				t.Helper()
				folder := filepath.Join(other, "scia/tree-1/DerivedData", module+".build")
				write(t, filepath.Join(folder, module+".swiftmodule"), module)
				path = filepath.Join(app, path)
				writeCode(t, path, id, filepath.Join(folder, "A.o"))
				b, err := readBinary(path)
				if err != nil {
					t.Fatal(err)
				}
				return b
			}
			own := compile(filepath.Join(tc.directory, "Scia.debug.dylib"), 1, "Scia")
			core := compile(filepath.Join(tc.frameworks, "SciaCore_-1A_PackageProduct.framework/SciaCore_-1A_PackageProduct"), 2, "SciaCore")
			writeCode(t, filepath.Join(app, tc.frameworks, "Prebuilt.framework/Prebuilt"), 3)
			loaded := []binary{own, core}
			if tc.info == "Info.plist" {
				if tests := compile("PlugIns/SciaTests.xctest/SciaTests", 4, "SciaTests"); tc.directory == "" {
					loaded = append(loaded, tests)
				}
			}
			reserved, err := Reserve([]string{app})
			if err = errors.Join(err, reserved.Keep()); err != nil {
				t.Fatal(err)
			}

			onThisMac(t, other, here)
			pid := launch(t, filepath.Join(app, tc.directory, "Scia"))
			folder := filepath.Join(here, received, own.build)
			for range 2 {
				settings, err := load([]string{"-p", pid})
				if err != nil {
					t.Fatal(err)
				}
				for _, want := range []string{"target.debug-file-search-paths " + quote(folder), "target.swift-module-search-paths " + quote(filepath.Join(folder, builtModules))} {
					if !slices.Contains(settings, "settings set "+want) {
						t.Errorf("%s is not in %q", want, settings)
					}
				}
			}
			for _, b := range loaded {
				if data, err := os.ReadFile(filepath.Join(folder, debugFile(b.build))); string(data) != b.path {
					t.Errorf("%s: %s %v", b.path, data, err)
				}
			}
			if modules, _ := filepath.Glob(filepath.Join(folder, builtModules, "*")); len(modules) != len(loaded) {
				t.Errorf("modules: %v", modules)
			}
			if data, _ := os.ReadFile(filepath.Join(here, "requests")); bytes.Count(data, []byte("\n")) != 1 {
				t.Errorf("requests: %s", data)
			}

			// mainを取り込んでいないbranchの入口が送るworkerは、フレームワークの分を残さない。
			if err := errors.Join(os.RemoveAll(folder), os.RemoveAll(filepath.Join(other, "scia/symbols", core.build+".dSYM"))); err != nil {
				t.Fatal(err)
			}
			write(t, filepath.Join(app, tc.frameworks, "Unreadable.framework/Unreadable"), "")
			settings, err := load([]string{"-p", pid})
			if len(settings) == 0 || err == nil || !strings.Contains(err.Error(), "SciaCore_-1A_PackageProduct") {
				t.Errorf("%q %v", settings, err)
			}
		})
	}
}

func TestAppsWithoutDebugInformationAreNotAskedFor(t *testing.T) {
	here := t.TempDir()
	onThisMac(t, otherMac(t), here)
	app := filepath.Join(here, "Scia.app")
	write(t, filepath.Join(app, "Info.plist"), "date")
	writeCode(t, filepath.Join(app, "Scia.debug.dylib"), 1)
	settings, err := load([]string{"-p", launch(t, filepath.Join(app, "Scia"))})
	if _, asked := os.Stat(filepath.Join(here, "requests")); len(settings) != 0 || err != nil || asked == nil {
		t.Errorf("%q %v", settings, err)
	}
}

// 別のMacに届かないと、app-symbolsはこのMacで走る。ビルドし直しても、受け取れるようにはならない。
func TestThisMacDoesNotHaveKeptSymbols(t *testing.T) {
	home := otherMac(t)
	build := fmt.Sprintf("%036d-%08d", 0, 0)
	here := Export([]string{build})
	if err := os.Mkdir(filepath.Join(home, "scia"), 0755); err != nil {
		t.Fatal(err)
	}
	if there := Export([]string{build}); here == nil || there == nil || here.Error() == there.Error() {
		t.Errorf("%v\n%v", here, there)
	}
}

func TestSymbolsBeingKeptAreWaitedFor(t *testing.T) {
	home := otherMac(t)
	app, _ := builtAt(t, "1", "Info.plist", "Scia.debug.dylib")
	reserved, err := Reserve([]string{app})
	if err != nil || len(reserved.binaries) != 1 {
		t.Fatalf("%v %v", reserved, err)
	}
	build, exported := reserved.binaries[0].build, make(chan error, 1)
	go func() { exported <- Export([]string{build}) }()
	select {
	case err := <-exported:
		t.Fatalf("did not wait: %v", err)
	case <-time.After(300 * time.Millisecond):
	}
	if err := reserved.Keep(); err != nil {
		t.Fatal(err)
	}
	if err := <-exported; err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(home, received, build, debugFile(build))); err != nil {
		t.Fatal(err)
	}
	// 残している途中で落ちたものは、待たない。
	other := build[:36] + "-00000000"
	if err := os.Mkdir(filepath.Join(reserved.directory, partialPrefix(other)+"99999999"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := Export([]string{other}); err == nil {
		t.Fatal("exported symbols that were not kept")
	}
	// 手元では、受け取ったものがあれば、足りないものがあっても受け取り直さない。
	limit := keepLimit
	keepLimit = 200 * time.Millisecond
	defer func() { keepLimit = limit }()
	if err := os.Mkdir(filepath.Join(reserved.directory, partialPrefix(other)+strconv.Itoa(os.Getpid())), 0755); err != nil {
		t.Fatal(err)
	}
	if err := Export([]string{build, other}); err == nil {
		t.Fatal("exported before all symbols were kept")
	}
}

func TestOldSymbolsAreRemoved(t *testing.T) {
	directory := t.TempDir()
	for i := range 4 {
		path := filepath.Join(directory, strconv.Itoa(i))
		if err := os.WriteFile(path, nil, 0644); err != nil {
			t.Fatal(err)
		}
		if err := os.Chtimes(path, time.Unix(int64(i), 0), time.Unix(int64(i), 0)); err != nil {
			t.Fatal(err)
		}
	}
	if err := keepNewest(directory, 2, func(name string) string { return name }); err != nil {
		t.Fatal(err)
	}
	entries, err := os.ReadDir(directory)
	if err != nil || len(entries) != 2 || entries[0].Name() != "2" || entries[1].Name() != "3" {
		t.Fatalf("%v %v", entries, err)
	}
}

// 1つのアプリから残すものの数は、フレームワークに分かれているかで変わる。
func TestTheLatestAppsAreKeptWhole(t *testing.T) {
	home := otherMac(t)
	parts := []string{"Scia.debug.dylib", "PlugIns/Share.appex/Share.debug.dylib", "Frameworks/SciaCore.framework/SciaCore", "Frameworks/MemoryCache.framework/MemoryCache"}
	var apps []string
	for i := range keptOnTheOtherMac + 1 {
		app := filepath.Join(t.TempDir(), "Scia.app")
		write(t, filepath.Join(app, "Info.plist"), strconv.Itoa(i))
		for id, part := range parts {
			writeCode(t, filepath.Join(app, part), byte(id), "/Users/runner/scia/tree-1/DerivedData/A.o")
		}
		reserved, err := Reserve([]string{app})
		if err = errors.Join(err, reserved.Keep()); err != nil {
			t.Fatal(err)
		}
		apps = append(apps, app)
	}
	for i, app := range apps {
		var kept []string
		for _, part := range parts {
			b, err := readBinary(filepath.Join(app, part))
			if err != nil {
				t.Fatal(err)
			}
			if _, err := os.Stat(filepath.Join(home, "scia/symbols", b.build+".dSYM")); err == nil {
				kept = append(kept, part)
			}
		}
		if want := parts[:min(i, 1)*len(parts)]; !slices.Equal(kept, want) {
			t.Errorf("%d: %q", i, kept)
		}
	}
}
