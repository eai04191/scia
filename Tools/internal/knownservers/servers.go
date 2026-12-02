package knownservers

import (
	"bytes"
	"compress/gzip"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"scia.tools/internal/tool"
	"sort"
	"strings"
)

var software = map[string]bool{"mastodon": true, "hometown": true, "fedibird": true, "kmyblue": true, "ecko": true, "pleroma": true, "akkoma": true, "sharkey": true, "iceshrimp": true, "iceshrimpnet": true, "firefish": true, "catodon": true}

type server struct {
	Domain   string  `json:"domain"`
	Software string  `json:"software"`
	Monthly  float64 `json:"monthly_active"`
}

func extra(domain string, fetch func(string) ([]byte, error)) (server, error) {
	fail := func(reason string) (server, error) {
		return server{}, fmt.Errorf("%sの%sため、リストを置き換えません", domain, reason)
	}
	data, err := fetch("https://" + domain + "/.well-known/nodeinfo")
	if err != nil {
		return fail("NodeInfoを読めない")
	}
	var discovery struct{ Links []struct{ Rel, Href string } }
	if json.Unmarshal(data, &discovery) != nil {
		return fail("NodeInfo 2.0の場所が分からない")
	}
	href := ""
	for _, link := range discovery.Links {
		if link.Rel == "http://nodeinfo.diaspora.software/ns/schema/2.0" {
			href = link.Href
			break
		}
	}
	if href == "" {
		return fail("NodeInfo 2.0の場所が分からない")
	}
	data, err = fetch(href)
	if err != nil {
		return fail("NodeInfoを読めない")
	}
	var node struct {
		Software struct{ Name string }
		Usage    struct {
			Users struct{ ActiveMonth *float64 }
		}
	}
	if json.Unmarshal(data, &node) != nil || node.Usage.Users.ActiveMonth == nil {
		return fail("月間アクティブ数が読めない")
	}
	if !software[node.Software.Name] {
		return fail("ソフトウェアが対象のソフトウェアでない")
	}
	return server{domain, node.Software.Name, *node.Usage.Users.ActiveMonth}, nil
}
func selectServers(all []server) []server {
	unique := map[string]bool{}
	var result []server
	for _, s := range all {
		if !software[s.Software] {
			continue
		}
		s.Domain = strings.Map(func(r rune) rune {
			if r >= 'A' && r <= 'Z' {
				return r + 32
			}
			return r
		}, s.Domain)
		if unique[s.Domain] {
			continue
		}
		unique[s.Domain] = true
		result = append(result, s)
	}
	sort.Slice(result, func(i, j int) bool {
		if result[i].Monthly != result[j].Monthly {
			return result[i].Monthly > result[j].Monthly
		}
		return result[i].Domain < result[j].Domain
	})
	return result
}
func Run(args []string) error {
	data, err := tool.Fetch("https://api.fedidb.org/datasets/servers.json.gz")
	if err != nil {
		return err
	}
	reader, err := gzip.NewReader(bytes.NewReader(data))
	if err != nil {
		return err
	}
	expanded, err := io.ReadAll(reader)
	reader.Close()
	if err != nil {
		return err
	}
	var all []server
	if err := json.Unmarshal(expanded, &all); err != nil {
		return err
	}
	extras, err := os.ReadFile("Tools/known-servers-extra.txt")
	if err != nil {
		return err
	}
	for line := range strings.Lines(string(extras)) {
		domain := strings.TrimSuffix(line, "\n")
		s, err := extra(domain, tool.Fetch)
		if err != nil {
			return err
		}
		all = append(all, s)
	}
	selected := selectServers(all)
	if len(selected) <= 1000 {
		return fmt.Errorf("サーバーが%d件しかないため、リストを置き換えません", len(selected))
	}
	social := false
	var output strings.Builder
	for _, s := range selected {
		if s.Domain == "" {
			return fmt.Errorf("リストに空の行があるため、置き換えません")
		}
		if s.Domain == "mastodon.social" {
			social = true
		}
		output.WriteString(s.Domain + "\n")
	}
	if !social {
		return fmt.Errorf("リストにmastodon.socialがないため、置き換えません")
	}
	path := "Packages/SciaCore/Sources/SciaCore/Auth/Resources/known-servers.txt"
	f, err := os.CreateTemp(filepath.Dir(path), ".known-servers-")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if _, err := f.WriteString(output.String()); err != nil {
		f.Close()
		return err
	}
	if err := f.Chmod(0644); err != nil {
		f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	if err := os.Rename(f.Name(), path); err != nil {
		return err
	}
	fmt.Printf("%d件のサーバーを書き出しました: %s\n", len(selected), path)
	return nil
}
