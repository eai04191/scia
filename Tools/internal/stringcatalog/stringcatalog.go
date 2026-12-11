// Package stringcatalog は、ビルドが書き出した文言（.stringsdata）とInfo.plistから、String Catalog（.xcstrings）を書き出す。
// XcodeのIDEはビルドのあとにカタログを同期するが、xcodebuildは同期しないので、make stringsでこれを走らせる。
package stringcatalog

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"

	"scia.tools/internal/tool"
)

// Catalog は、1つのString Catalogと、その文言を書き出すビルドの場所。
type Catalog struct {
	// リポジトリのルートからのカタログのパス
	Path string
	// Build/Intermediates.noindexからの、ターゲットのビルドの場所
	Build string
	// ビルドの対応表（<Module>-OutputFileMap.json）の名前の頭
	Module string
	// カタログに入れる文言を書くソースのフォルダー
	Sources string
	// 開発者だけが見る画面のフォルダー。lintのios_wordingと同じ範囲にそろえる
	Excluded []string
}

var catalogs = []Catalog{
	{
		Path:     "Packages/SciaCore/Sources/SciaCore/Localizable.xcstrings",
		Build:    "SciaCore.build/Debug-iphonesimulator/SciaCore-t.build",
		Module:   "SciaCore",
		Sources:  "Packages/SciaCore/Sources/SciaCore/",
		Excluded: []string{"Packages/SciaCore/Sources/SciaCore/Tuning/"},
	},
	{
		Path:     "App/Resources/Localizable.xcstrings",
		Build:    "Scia.build/Debug-iphonesimulator/Scia.build",
		Module:   "Scia",
		Sources:  "App/Sources/",
		Excluded: []string{"App/Sources/Debug/", "App/Sources/DiscomfortReport/"},
	},
}

const infoPlistCatalog = "App/Resources/InfoPlist.xcstrings"
const builtInfoPlist = "Build/Products/Debug-iphonesimulator/Scia.app/Info.plist"

// Run は`Tools/run sync-strings [--check] <DerivedData> <arch>`の本体。
func Run(args []string) error {
	check := len(args) > 0 && args[0] == "--check"
	if check {
		args = args[1:]
	}
	if len(args) != 2 {
		return fmt.Errorf("使い方: Tools/run sync-strings [--check] <DerivedData> <arch>")
	}
	derived, arch := args[0], args[1]
	root := tool.Root()
	outputs := map[string][]byte{}
	for _, catalog := range catalogs {
		objects := filepath.Join(derived, "Build/Intermediates.noindex", catalog.Build, "Objects-normal", arch)
		files, err := stringsdataFiles(root, objects, catalog)
		if err != nil {
			return err
		}
		synced, err := sync(filepath.Join(root, catalog.Path), files)
		if err != nil {
			return fmt.Errorf("%s: %w", catalog.Path, err)
		}
		outputs[catalog.Path] = synced
	}
	var info map[string]any
	if err := readPlist(filepath.Join(derived, builtInfoPlist), &info); err != nil {
		return fmt.Errorf("error: %s を読めません。make buildのあとに走らせる: %w", builtInfoPlist, err)
	}
	current, err := os.ReadFile(filepath.Join(root, infoPlistCatalog))
	if os.IsNotExist(err) {
		current = nil
	} else if err != nil {
		return err
	}
	infoPlist, err := InfoPlist(info, current)
	if err != nil {
		return err
	}
	outputs[infoPlistCatalog] = infoPlist
	var paths []string
	for path := range outputs {
		paths = append(paths, path)
	}
	sort.Strings(paths)
	var stale []string
	for _, path := range paths {
		old, err := os.ReadFile(filepath.Join(root, path))
		if err != nil && !os.IsNotExist(err) {
			return err
		}
		if bytes.Equal(old, outputs[path]) {
			continue
		}
		stale = append(stale, path)
		if !check {
			if err := os.WriteFile(filepath.Join(root, path), outputs[path], 0644); err != nil {
				return err
			}
		}
	}
	if check && len(stale) > 0 {
		return fmt.Errorf("error: 次のString Catalogがソースの文言と合っていません。make stringsを走らせてcommitする: %s", strings.Join(stale, ", "))
	}
	return nil
}

// stringsdataFiles は、ビルドの対応表に載ったソースのうち、カタログに入れるものの.stringsdataを返す。
// .stringsdataはソースと同じ名前でObjects-normalに書かれる。ないか、ソースをコンパイルしたあとに変えていれば失敗する。
// コンパイラーは、中身が変わらない.stringsdataと.oを上書きしない。ソースの時刻だけ進めてコンパイルし直しても、どちらも古いまま残る。
// そのため、コンパイルした時刻は、コンパイルのたびに書く診断ファイル（.dia）も合わせた最も新しいもので見る。
func stringsdataFiles(root, objects string, catalog Catalog) ([]string, error) {
	mapPath := filepath.Join(objects, catalog.Module+"-OutputFileMap.json")
	data, err := os.ReadFile(mapPath)
	if err != nil {
		return nil, fmt.Errorf("error: %s がありません。make buildのあとに走らせる", mapPath)
	}
	var mapping map[string]struct {
		Object      string `json:"object"`
		Diagnostics string `json:"diagnostics"`
	}
	if err := json.Unmarshal(data, &mapping); err != nil {
		return nil, fmt.Errorf("%s: %w", mapPath, err)
	}
	var sources []string
	for source := range mapping {
		if relative, ok := strings.CutPrefix(source, root+"/"); ok && Included(relative, catalog) {
			sources = append(sources, source)
		}
	}
	if len(sources) == 0 {
		return nil, fmt.Errorf("error: %s に %s のソースが載っていません", mapPath, catalog.Sources)
	}
	sort.Strings(sources)
	var files []string
	for _, source := range sources {
		file := filepath.Join(objects, strings.TrimSuffix(filepath.Base(source), ".swift")+".stringsdata")
		built, err := os.Stat(file)
		if err != nil {
			return nil, fmt.Errorf("error: %s がありません。make buildのあとに走らせる", file)
		}
		compiled := built.ModTime()
		for _, output := range []string{mapping[source].Object, mapping[source].Diagnostics} {
			if info, err := os.Stat(output); err == nil && info.ModTime().After(compiled) {
				compiled = info.ModTime()
			}
		}
		edited, err := os.Stat(source)
		if err != nil {
			return nil, err
		}
		if compiled.Before(edited.ModTime()) {
			return nil, fmt.Errorf("error: %s をビルドしたあとに変えています。make buildのあとに走らせる", strings.TrimPrefix(source, root+"/"))
		}
		files = append(files, file)
	}
	return files, nil
}

// Included は、リポジトリのルートからのパスのソースの文言を、カタログに入れるか。
func Included(path string, catalog Catalog) bool {
	if !strings.HasPrefix(path, catalog.Sources) || !strings.HasSuffix(path, ".swift") {
		return false
	}
	for _, excluded := range catalog.Excluded {
		if strings.HasPrefix(path, excluded) {
			return false
		}
	}
	return true
}

// sync は、カタログの複製をxcstringstoolで.stringsdataに合わせ、Finishで仕上げたものを返す。カタログそのものは変えない。
func sync(path string, files []string) ([]byte, error) {
	current, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	dir, err := os.MkdirTemp("", "sync-strings")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(dir)
	// xcstringstoolは、カタログのファイルの名前をテーブルの名前として、同じテーブルの文言だけを入れる。
	copied := filepath.Join(dir, filepath.Base(path))
	if err := os.WriteFile(copied, current, 0644); err != nil {
		return nil, err
	}
	args := []string{"xcstringstool", "sync", copied}
	for _, file := range files {
		args = append(args, "--stringsdata", file)
	}
	if _, err := tool.Output("xcrun", args...); err != nil {
		return nil, fmt.Errorf("xcstringstool sync: %w", err)
	}
	synced, err := os.ReadFile(copied)
	if err != nil {
		return nil, err
	}
	return Finish(synced)
}

// Finish は、xcstringstoolが同期したカタログから、ソースから消えた文言を除き、「タップ」を含む文言にMacの値を付ける。
func Finish(data []byte) ([]byte, error) {
	var catalog map[string]any
	if err := decode(data, &catalog); err != nil {
		return nil, err
	}
	entries, ok := catalog["strings"].(map[string]any)
	if !ok {
		return nil, fmt.Errorf("stringsがないカタログです")
	}
	for key, value := range entries {
		entry, ok := value.(map[string]any)
		if !ok {
			return nil, fmt.Errorf("%q: 文言の形ではありません", key)
		}
		if entry["extractionState"] == "stale" {
			delete(entries, key)
			continue
		}
		if strings.Contains(key, "タップ") {
			localizations, err := localizationsOf(key, entry)
			if err != nil {
				return nil, err
			}
			localizations["ja"] = map[string]any{
				"variations": map[string]any{
					"device": map[string]any{
						"mac":   stringUnit(strings.ReplaceAll(key, "タップ", "クリック")),
						"other": stringUnit(key),
					},
				},
			}
		}
	}
	return Encode(catalog)
}

// localizationsOf は、文言の言語ごとの値を返す。なければ足す。日本語の値だけを書き換え、ほかの言語の訳を残すため。
func localizationsOf(key string, entry map[string]any) (map[string]any, error) {
	value, ok := entry["localizations"]
	if !ok {
		localizations := map[string]any{}
		entry["localizations"] = localizations
		return localizations, nil
	}
	localizations, ok := value.(map[string]any)
	if !ok {
		return nil, fmt.Errorf("%q: localizationsが言語ごとの値の形ではありません", key)
	}
	return localizations, nil
}

func stringUnit(value string) map[string]any {
	return map[string]any{"stringUnit": map[string]any{"state": "translated", "value": value}}
}

// InfoPlist は、ビルドしたアプリのInfo.plistの、許可を求めるときに出す文言（〜UsageDescription）のカタログを返す。
// currentは今のカタログで、なければnil。Info.plistに残っている文言の、ほかの言語の訳を残す。
func InfoPlist(info map[string]any, current []byte) ([]byte, error) {
	previous := map[string]any{}
	if current != nil {
		var catalog map[string]any
		if err := decode(current, &catalog); err != nil {
			return nil, err
		}
		if entries, ok := catalog["strings"].(map[string]any); ok {
			previous = entries
		}
	}
	entries := map[string]any{}
	for key, value := range info {
		text, ok := value.(string)
		if !ok || !strings.HasSuffix(key, "UsageDescription") {
			continue
		}
		entry, ok := previous[key].(map[string]any)
		if !ok {
			entry = map[string]any{}
		}
		localizations, err := localizationsOf(key, entry)
		if err != nil {
			return nil, err
		}
		entry["extractionState"] = "extracted_with_value"
		localizations["ja"] = map[string]any{"stringUnit": map[string]any{"state": "new", "value": text}}
		entries[key] = entry
	}
	if len(entries) == 0 {
		return nil, fmt.Errorf("error: Info.plistに許可を求めるときに出す文言（〜UsageDescription）がありません")
	}
	return Encode(map[string]any{"sourceLanguage": "ja", "strings": entries, "version": "1.0"})
}

var (
	keySeparator = regexp.MustCompile(`(?m)^(\s*"(?:[^"\\]|\\.)*"): `)
	emptyObject  = regexp.MustCompile(`(?m)^(\s*)(.*)\{\}(,?)$`)
)

// Encode は、XcodeとxcstringstoolがString Catalogを書くのと同じ書式で書く。書き出したものをXcodeで開いても、書式だけの差分が出ないようにするため。
func Encode(catalog map[string]any) ([]byte, error) {
	var buffer bytes.Buffer
	encoder := json.NewEncoder(&buffer)
	encoder.SetEscapeHTML(false)
	encoder.SetIndent("", "  ")
	if err := encoder.Encode(catalog); err != nil {
		return nil, err
	}
	out := bytes.TrimSuffix(buffer.Bytes(), []byte("\n"))
	out = keySeparator.ReplaceAll(out, []byte("$1 : "))
	out = emptyObject.ReplaceAll(out, []byte("$1$2{\n\n$1}$3"))
	return out, nil
}

func decode(data []byte, out any) error {
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.UseNumber()
	return decoder.Decode(out)
}

func readPlist(path string, out any) error {
	data, err := tool.Output("plutil", "-convert", "json", "-o", "-", path)
	if err != nil {
		return err
	}
	return json.Unmarshal(data, out)
}
