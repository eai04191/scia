package settingscompat

import (
	"encoding/json"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"scia.tools/internal/tool"
	"sort"
	"strings"
)

type Oneofs map[string][]string

var packageRE = regexp.MustCompile(`^package\s+([\w.]+)\s*;`)
var scopeRE = regexp.MustCompile(`^(message|oneof|enum)\s+(\w+)\s*\{`)
var fieldRE = regexp.MustCompile(`^[\w.]+\s+(\w+)\s*=`)

func Parse(text string) (Oneofs, error) {
	result := Oneofs{}
	pkg := ""
	var names, kinds []string
	for _, raw := range strings.Split(text, "\n") {
		line := strings.TrimSpace(strings.SplitN(raw, "//", 2)[0])
		if line == "" {
			continue
		}
		if m := packageRE.FindStringSubmatch(line); m != nil {
			pkg = m[1]
			continue
		}
		if m := scopeRE.FindStringSubmatch(line); m != nil {
			kinds = append(kinds, m[1])
			names = append(names, m[2])
			if m[1] == "oneof" {
				result[pkg+"."+strings.Join(names, ".")] = []string{}
			}
			continue
		}
		if strings.HasPrefix(line, "}") {
			if len(names) == 0 {
				return nil, fmt.Errorf("unexpected closing brace")
			}
			names = names[:len(names)-1]
			kinds = kinds[:len(kinds)-1]
			continue
		}
		if len(kinds) > 0 && kinds[len(kinds)-1] == "oneof" {
			if m := fieldRE.FindStringSubmatch(line); m != nil {
				key := pkg + "." + strings.Join(names, ".")
				result[key] = append(result[key], m[1])
			}
		}
	}
	return result, nil
}
func difference(a, b []string) []string {
	seen := map[string]bool{}
	for _, s := range b {
		seen[s] = true
	}
	out := map[string]bool{}
	for _, s := range a {
		if !seen[s] {
			out[s] = true
		}
	}
	var r []string
	for s := range out {
		r = append(r, s)
	}
	sort.Strings(r)
	return r
}
func CompareOneofs(before, after Oneofs) []string {
	var errors []string
	var keys []string
	for k := range before {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		now, ok := after[k]
		if k == "scia.settings.v1.Value.kind" || !ok {
			continue
		}
		if added := difference(now, before[k]); len(added) > 0 {
			errors = append(errors, "既存のoneof "+k+" に候補を足している: "+strings.Join(added, ", "))
		}
	}
	return errors
}

type Key struct {
	Kinds  []string  `json:"kinds"`
	Values *[]string `json:"values"`
}

func CompareKeys(before, after map[string]Key) []string {
	var errors []string
	var keys []string
	for k := range before {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		spec := before[k]
		now, ok := after[k]
		if !ok {
			errors = append(errors, "設定のキー "+k+" を消している")
			continue
		}
		if lost := difference(spec.Kinds, now.Kinds); len(lost) > 0 {
			errors = append(errors, "設定のキー "+k+" の種類 "+strings.Join(lost, ", ")+" を消している")
		}
		if spec.Values != nil {
			if now.Values != nil {
				if lost := difference(*spec.Values, *now.Values); len(lost) > 0 {
					errors = append(errors, "設定のキー "+k+" の選べる値 "+strings.Join(lost, ", ")+" を消している")
				}
			}
		} else if now.Values != nil {
			errors = append(errors, "設定のキー "+k+" の選べる値を、自由な値から限っている")
		}
	}
	return errors
}
func readOneofs(dir string) (Oneofs, error) {
	result := Oneofs{}
	err := filepath.WalkDir(dir, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() || filepath.Ext(path) != ".proto" {
			return nil
		}
		data, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		parsed, err := Parse(string(data))
		if err != nil {
			return fmt.Errorf("%s: %w", path, err)
		}
		for k, v := range parsed {
			result[k] = v
		}
		return nil
	})
	return result, err
}
func Run(args []string) error {
	if handled, err := tool.SelfTest(args, "settingscompat", "ok"); handled {
		return err
	}
	if len(args) != 4 {
		return fmt.Errorf("使い方: Tools/run check-settings-compat <mainのProtoのフォルダー> <今のProtoのフォルダー> <mainのキーの一覧> <今のキーの一覧>")
	}
	before, err := readOneofs(args[0])
	if err != nil {
		return err
	}
	after, err := readOneofs(args[1])
	if err != nil {
		return err
	}
	problems := CompareOneofs(before, after)
	data, err := os.ReadFile(args[2])
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	if err == nil {
		var b, a map[string]Key
		if err = json.Unmarshal(data, &b); err != nil {
			return err
		}
		data, err = os.ReadFile(args[3])
		if err != nil {
			return err
		}
		if err = json.Unmarshal(data, &a); err != nil {
			return err
		}
		problems = append(problems, CompareKeys(b, a)...)
	}
	for _, p := range problems {
		fmt.Fprintln(os.Stderr, "error: "+p)
	}
	if len(problems) > 0 {
		return tool.ExitCode(1)
	}
	return nil
}
