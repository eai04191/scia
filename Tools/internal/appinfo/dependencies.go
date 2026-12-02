package appinfo

import (
	"encoding/json"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"scia.tools/internal/tool"
	"sort"
	"strings"
)

type Publication struct {
	Kind        string `json:"kind"`
	LicenseID   string `json:"licenseId,omitempty"`
	Reason      string `json:"reason,omitempty"`
	EvidenceURL string `json:"evidenceURL,omitempty"`
}
type Dependency struct {
	Identity     string            `json:"identity"`
	Source       string            `json:"source"`
	LicenseFiles map[string]string `json:"licenseFiles"`
	Publication  Publication       `json:"publication"`
}
type dependencyPin struct {
	Checkout string `json:"-"`
	Identity string `json:"identity"`
	Location string `json:"location"`
	Kind     string `json:"kind"`
	State    struct {
		Revision string `json:"revision"`
	} `json:"state"`
}
type dependencyGraph struct {
	Path         string            `json:"path"`
	Identity     string            `json:"identity"`
	URL          string            `json:"url"`
	Dependencies []dependencyGraph `json:"dependencies"`
}

func validHTTPS(value string) bool {
	u, err := url.Parse(value)
	return err == nil && u.Scheme == "https" && u.Host != ""
}

func validateDependencies(info Info) error {
	licenses := map[string]License{}
	for _, l := range info.Licenses {
		if l.ID == "" {
			continue
		}
		if _, exists := licenses[l.ID]; exists {
			return fmt.Errorf("licensesのidが重複しています: %s", l.ID)
		}
		licenses[l.ID] = l
	}
	seen := map[string]bool{}
	for _, d := range info.Dependencies {
		if strings.TrimSpace(d.Identity) == "" || seen[d.Identity] {
			return fmt.Errorf("dependenciesのidentityが空か重複しています: %s", d.Identity)
		}
		seen[d.Identity] = true
		if !validHTTPS(d.Source) {
			return fmt.Errorf("%sのsourceが不正です", d.Identity)
		}
		if err := validateLicenseFiles(d.LicenseFiles); err != nil {
			return fmt.Errorf("%s: %w", d.Identity, err)
		}
		p := d.Publication
		switch p.Kind {
		case "include":
			l, exists := licenses[p.LicenseID]
			if !exists || !l.App || p.Reason != "" || p.EvidenceURL != "" {
				return fmt.Errorf("%sのincludeにはアプリ掲載対象のlicenseIdだけを指定してください", d.Identity)
			}
		case "omit":
			if strings.TrimSpace(p.Reason) == "" || !validHTTPS(p.EvidenceURL) || p.LicenseID != "" {
				return fmt.Errorf("%sのomitにはreasonとhttpsのevidenceURLを指定し、licenseIdを指定しないでください", d.Identity)
			}
		default:
			return fmt.Errorf("%sのpublication.kindはincludeかomitにしてください", d.Identity)
		}
	}
	return nil
}

func compareDependencies(info Info, pins map[string]dependencyPin) error {
	if err := validateDependencies(info); err != nil {
		return err
	}
	decisions := map[string]Dependency{}
	for _, d := range info.Dependencies {
		decisions[d.Identity] = d
	}
	var problems []string
	for id, pin := range pins {
		d, ok := decisions[id]
		if !ok {
			problems = append(problems, id+": 掲載判断がありません。Config/app-info.jsonのdependenciesに追加してください")
			continue
		}
		if d.Source != pin.Location {
			problems = append(problems, id+": 依存の取得先が変わりました。ライセンスを確認し、sourceを更新してください")
		}
		files, err := readLicenseFiles(pin.Checkout, d.LicenseFiles)
		if err != nil {
			problems = append(problems, id+": "+err.Error())
			continue
		}
		for path, hash := range files {
			if old, exists := d.LicenseFiles[path]; !exists || old != hash {
				problems = append(problems, fmt.Sprintf("%s: %sが追加または変更されました（SHA-256: %s）。ライセンスを確認してlicenseFilesを更新してください", id, path, hash))
			}
		}
		for path := range d.LicenseFiles {
			if _, exists := files[path]; !exists {
				problems = append(problems, id+": "+path+"が削除されました。掲載判断とlicenseFilesを確認してください")
			}
		}
	}
	for id := range decisions {
		if _, ok := pins[id]; !ok {
			problems = append(problems, id+": 削除済みの依存の掲載判断が残っています")
		}
	}
	sort.Strings(problems)
	if len(problems) > 0 {
		return fmt.Errorf("依存のライセンス確認が必要です:\n%s", strings.Join(problems, "\n"))
	}
	return nil
}

func graphPins(graph dependencyGraph, pins []dependencyPin) (map[string]dependencyPin, error) {
	byID := map[string]dependencyPin{}
	for _, p := range pins {
		if _, exists := byID[p.Identity]; exists {
			return nil, fmt.Errorf("Package.resolvedのidentityが重複しています: %s", p.Identity)
		}
		if p.Kind != "remoteSourceControl" || p.State.Revision == "" {
			return nil, fmt.Errorf("%s: 検査できない依存形式です: %s", p.Identity, p.Kind)
		}
		byID[p.Identity] = p
	}
	found := map[string]dependencyPin{}
	var walk func(dependencyGraph) error
	walk = func(node dependencyGraph) error {
		for _, child := range node.Dependencies {
			if !filepath.IsAbs(child.URL) {
				p, ok := byID[child.Identity]
				if !ok || p.Location != child.URL {
					return fmt.Errorf("%s: 依存グラフに対応するPackage.resolvedの記録がありません", child.Identity)
				}
				p.Checkout = child.Path
				found[child.Identity] = p
			}
			if err := walk(child); err != nil {
				return err
			}
		}
		return nil
	}
	if err := walk(graph); err != nil {
		return nil, err
	}
	if len(found) != len(byID) {
		return nil, fmt.Errorf("Package.resolvedに依存グラフにない記録があります。依存を解決し直してください")
	}
	return found, nil
}

func readDependencyPins(root string) (map[string]dependencyPin, error) {
	data, err := tool.Output("xcodegen", "dump", "--spec", filepath.Join(root, "project.yml"), "--type", "json")
	if err != nil {
		return nil, fmt.Errorf("project.ymlの読み取り: %w", err)
	}
	var spec struct {
		Packages map[string]struct {
			Path string `json:"path"`
		} `json:"packages"`
	}
	if err := json.Unmarshal(data, &spec); err != nil {
		return nil, err
	}
	names := make([]string, 0, len(spec.Packages))
	for name := range spec.Packages {
		names = append(names, name)
	}
	sort.Strings(names)
	result := map[string]dependencyPin{}
	for _, name := range names {
		path := spec.Packages[name].Path
		if path == "" {
			return nil, fmt.Errorf("%s: project.ymlのリモートパッケージはまだ検査できません。掲載判断を確認する検査を対応させてください", name)
		}
		if !filepath.IsAbs(path) {
			path = filepath.Join(root, path)
		}
		// make checkのtest-coreと同じ.buildを使うと、SwiftPMのロック待ちになる。
		scratch := filepath.Join(root, "DerivedData", "app-info-packages", name)
		data, err := tool.Output("swift", "package", "--package-path", path, "--scratch-path", scratch, "--disable-automatic-resolution", "show-dependencies", "--format", "json")
		if err != nil {
			return nil, fmt.Errorf("%sの依存を確認できません。Package.resolvedと依存宣言を確認してください: %w", name, err)
		}
		var graph dependencyGraph
		if err := json.Unmarshal(data, &graph); err != nil {
			return nil, err
		}
		resolved, err := os.ReadFile(filepath.Join(path, "Package.resolved"))
		if err != nil && !os.IsNotExist(err) {
			return nil, err
		}
		var lock struct {
			Pins []dependencyPin `json:"pins"`
		}
		if err == nil {
			if err := json.Unmarshal(resolved, &lock); err != nil {
				return nil, err
			}
		}
		pins, err := graphPins(graph, lock.Pins)
		if err != nil {
			return nil, fmt.Errorf("%s: %w", name, err)
		}
		for id, p := range pins {
			if previous, exists := result[id]; exists && (previous.Location != p.Location || previous.State != p.State) {
				return nil, fmt.Errorf("%s: パッケージ間で取得先またはリビジョンが異なります", id)
			}
			result[id] = p
		}
	}
	return result, nil
}
