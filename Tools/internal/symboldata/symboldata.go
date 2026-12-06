package symboldata

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"scia.tools/internal/buildutil"
	"scia.tools/internal/tool"
	"strings"
)

// Category は、アイコンの分類。見出しはSciaCoreのString Catalogにあり、キーから引く。
type Category struct {
	Key  string `json:"key"`
	Icon string `json:"icon"`
}
type Symbol struct {
	Name       string   `json:"n"`
	Fill       string   `json:"f,omitempty"`
	IOS        string   `json:"i"`
	Categories []int    `json:"c,omitempty"`
	Keywords   []string `json:"k,omitempty"`
}
type Data struct {
	MacOS      string     `json:"macOS"`
	Categories []Category `json:"categories"`
	Symbols    []Symbol   `json:"symbols"`
}

func Run(args []string) error {
	resources := "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources"
	enhancedPath := "/Applications/SF Symbols.app/Contents/Resources/symbols_with_enhanced_keywords.plist"
	output := "Packages/SciaCore/Sources/SciaCore/SymbolPalette/Resources/symbols.json"
	if _, err := os.Stat(enhancedPath); err != nil {
		return fmt.Errorf("%sがない。検索の語を足すのに使うので、AppleのサイトからSF Symbolsのアプリを入れてから作り直す", enhancedPath)
	}
	var enhanced map[string][]string
	if err := buildutil.ReadPlist(enhancedPath, &enhanced); err != nil {
		return err
	}
	load := func(name string, v any) error { return buildutil.ReadPlist(filepath.Join(resources, name), v) }
	var categories []Category
	var availability struct {
		Releases map[string]map[string]string `json:"year_to_release"`
		Symbols  map[string]string            `json:"symbols"`
	}
	var symbolCategories, search map[string][]string
	var restricted, fills map[string]string
	var order []string
	for _, item := range []struct {
		name  string
		value any
	}{{"categories.plist", &categories}, {"name_availability.plist", &availability}, {"symbol_categories.plist", &symbolCategories}, {"symbol_search.plist", &search}, {"symbol_restrictions.strings", &restricted}, {"symbol_order.plist", &order}, {"nofill_to_fill.strings", &fills}} {
		if err := load(item.name, item.value); err != nil {
			return err
		}
	}
	data, err := Build(categories, availability.Releases, availability.Symbols, symbolCategories, search, enhanced, restricted, order)
	if err != nil {
		return err
	}
	for i, symbol := range data.Symbols {
		data.Symbols[i].Fill = fills[symbol.Name]
	}
	version, err := tool.Output("sw_vers", "-productVersion")
	if err != nil {
		return err
	}
	data.MacOS = strings.TrimSpace(string(version))
	if err := os.MkdirAll(filepath.Dir(output), 0755); err != nil {
		return err
	}
	f, err := os.Create(output)
	if err != nil {
		return err
	}
	e := json.NewEncoder(f)
	e.SetEscapeHTML(false)
	err = e.Encode(data)
	closeErr := f.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	fmt.Printf("%s: %d symbols in %d categories, %d restricted symbols skipped\n", output, len(data.Symbols), len(data.Categories), len(restricted))
	return nil
}
func Build(categories []Category, releases map[string]map[string]string, available map[string]string, symbolCategories, search, enhanced map[string][]string, restricted map[string]string, order []string) (Data, error) {
	data := Data{Categories: []Category{}, Symbols: []Symbol{}}
	index := map[string]int{}
	for _, c := range categories {
		if c.Key == "all" || c.Key == "whatsnew" {
			continue
		}
		index[c.Key] = len(data.Categories)
		data.Categories = append(data.Categories, c)
	}
	names := map[string]bool{}
	for _, n := range order {
		names[n] = true
	}
	for _, name := range order {
		if _, ok := restricted[name]; ok {
			continue
		}
		year, ok := available[name]
		if !ok {
			continue
		}
		if i := strings.LastIndex(name, "."); i >= 0 && localized[name[i+1:]] && names[name[:i]] {
			continue
		}
		ios, ok := releases[year]["iOS"]
		if !ok {
			return data, fmt.Errorf("iOS availability missing: %s", name)
		}
		s := Symbol{Name: name, IOS: ios}
		for _, c := range symbolCategories[name] {
			if i, ok := index[c]; ok {
				s.Categories = append(s.Categories, i)
			}
		}
		seen := map[string]bool{}
		for _, terms := range [][]string{search[name], enhanced[name]} {
			for _, term := range terms {
				if !seen[term] {
					s.Keywords = append(s.Keywords, term)
					seen[term] = true
				}
			}
		}
		data.Symbols = append(data.Symbols, s)
	}
	return data, nil
}

var localized = map[string]bool{"ar": true, "bn": true, "el": true, "gu": true, "he": true, "hi": true, "ja": true, "km": true, "kn": true, "ko": true, "ml": true, "mni": true, "mr": true, "my": true, "or": true, "pa": true, "rtl": true, "ru": true, "sat": true, "si": true, "ta": true, "te": true, "th": true, "zh": true}
