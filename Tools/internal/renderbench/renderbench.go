package renderbench

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"scia.tools/internal/tool"
	"sort"
	"strconv"
)

var measurements = regexp.MustCompile(`RENDER_BENCH layout=(true|false) sample=(\d+) rows=(\d+) ms=([\d.]+)`)
var success = regexp.MustCompile(`\*\* TEST (?:EXECUTE )?SUCCEEDED \*\*`)
var failure = regexp.MustCompile(`\*\* TEST (?:EXECUTE )?(?:FAILED|INTERRUPTED) \*\*`)
var measured = regexp.MustCompile(`Test measureRows\(layout:\).* passed after`)

type Summary struct {
	Rows    int        `json:"rows_per_sample"`
	Samples int        `json:"samples"`
	Median  float64    `json:"median_ms"`
	Range   [2]float64 `json:"range_ms"`
}

func Summarize(text string) (map[string]Summary, error) {
	if !success.MatchString(text) || failure.MatchString(text) {
		return nil, fmt.Errorf("xcodebuildが成功した計測ログではありません。")
	}
	if !measured.MatchString(text) {
		return nil, fmt.Errorf("計測テストの成功がありません。")
	}
	results := map[string]map[int]float64{"false": {}, "true": {}}
	for _, m := range measurements.FindAllStringSubmatch(text, -1) {
		sample, err := strconv.Atoi(m[2])
		if err != nil {
			return nil, err
		}
		if _, ok := results[m[1]][sample]; ok {
			return nil, fmt.Errorf("重複した計測: ('%s', %d)", m[1], sample)
		}
		if m[3] != "500" {
			return nil, fmt.Errorf("行数が500ではありません。")
		}
		value, err := strconv.ParseFloat(m[4], 64)
		if err != nil {
			return nil, err
		}
		results[m[1]][sample] = value
	}
	out := map[string]Summary{}
	for layout, values := range results {
		if len(values) != 9 {
			return nil, fmt.Errorf("計測は各モードのsample=0〜8が必要です。")
		}
		var sorted []float64
		for i := 0; i < 9; i++ {
			v, ok := values[i]
			if !ok {
				return nil, fmt.Errorf("計測は各モードのsample=0〜8が必要です。")
			}
			sorted = append(sorted, v)
		}
		sort.Float64s(sorted)
		key := "configuration"
		if layout == "true" {
			key += "_and_layout"
		}
		out[key] = Summary{500, 9, sorted[4], [2]float64{sorted[0], sorted[8]}}
	}
	return out, nil
}
func Run(args []string) error {
	if len(args) != 1 {
		return fmt.Errorf("usage: Tools/run render-bench-summary <log>")
	}
	data, err := os.ReadFile(args[0])
	if err != nil {
		return err
	}
	summary, err := Summarize(string(data))
	if err != nil {
		return err
	}
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	return enc.Encode(summary)
}
func Prepare(args []string) error {
	dir := tool.Path("AppTests", "RenderSettingsBenchmarkGenerated")
	name := "RenderSettingsBenchmarkTests.swift"
	if len(args) == 1 && args[0] == "clean" {
		for _, f := range []string{name, "BaselinePostContentBuilder.swift", "SnapshotPostContentBuilder.swift"} {
			if err := os.Remove(filepath.Join(dir, f)); err != nil && !os.IsNotExist(err) {
				return err
			}
		}
		if err := os.Remove(dir); err != nil && !os.IsNotExist(err) {
			return err
		}
		return nil
	}
	if len(args) > 0 {
		return fmt.Errorf("usage: Tools/run render-bench-prepare [clean]")
	}
	if _, err := os.Stat(dir); err == nil {
		return fmt.Errorf("生成先が存在します。先にcleanしてください。")
	}
	if err := os.Mkdir(dir, 0755); err != nil {
		return err
	}
	data, err := os.ReadFile(tool.Path("Tools", "RenderSettingsBenchmark", name))
	if err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(dir, name), data, 0644)
}
