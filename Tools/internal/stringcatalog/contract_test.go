package stringcatalog

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func collectJapaneseStringUnits(v any, out *[]string) {
	switch node := v.(type) {
	case map[string]any:
		if su, ok := node["stringUnit"].(map[string]any); ok {
			if val, ok := su["value"].(string); ok {
				*out = append(*out, val)
			}
		}
		for k, child := range node {
			if k == "stringUnit" {
				continue
			}
			collectJapaneseStringUnits(child, out)
		}
	case []any:
		for _, child := range node {
			collectJapaneseStringUnits(child, out)
		}
	}
}

func checkCatalogContract(data []byte) ([]string, error) {
	var root map[string]any
	if err := json.Unmarshal(data, &root); err != nil {
		return nil, err
	}
	stringsMap, _ := root["strings"].(map[string]any)
	var violations []string
	for key, raw := range stringsMap {
		entry, _ := raw.(map[string]any)
		vals := []string{key}
		if locs, ok := entry["localizations"].(map[string]any); ok {
			if ja, ok := locs["ja"]; ok {
				collectJapaneseStringUnits(ja, &vals)
			}
		}
		for _, v := range vals {
			if strings.HasSuffix(v, "中…") || strings.HasSuffix(v, "中...") {
				violations = append(violations, "trailing-ellipsis: "+key+" -> "+v)
			}
			if strings.Contains(v, "SF Symbols") {
				violations = append(violations, "sf-symbols: "+key+" -> "+v)
			}
		}
	}
	return violations, nil
}

func TestSciaCoreCatalogContract(t *testing.T) {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("failed to locate test file")
	}
	repoRoot := filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", ".."))
	catalogPath := filepath.Join(repoRoot, "Packages", "SciaCore", "Sources", "SciaCore", "Localizable.xcstrings")
	data, err := os.ReadFile(catalogPath)
	if err != nil {
		t.Fatalf("read catalog: %v", err)
	}
	violations, err := checkCatalogContract(data)
	if err != nil {
		t.Fatalf("parse catalog: %v", err)
	}
	if len(violations) > 0 {
		t.Fatalf("catalog contract violations: %v", violations)
	}
}

func TestCatalogContractChecksVariations(t *testing.T) {
	sample := `{
		"sourceLanguage": "ja",
		"strings": {
			"sample": {
				"localizations": {
					"ja": {
						"variations": {
							"device": {
								"mac": { "stringUnit": { "state": "translated", "value": "SF Symbolsを読み込み中…" } }
							},
							"plural": {
								"other": { "stringUnit": { "state": "translated", "value": "%lld件を処理中..." } }
							}
						}
					}
				}
			}
		}
	}`
	violations, err := checkCatalogContract([]byte(sample))
	if err != nil {
		t.Fatalf("parse sample: %v", err)
	}
	if len(violations) != 3 {
		t.Fatalf("expected 3 violations (sf-symbols + 2 trailing-ellipsis), got %d: %v", len(violations), violations)
	}
}
