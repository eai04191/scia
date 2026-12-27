package guards

import (
	"path/filepath"
	"scia.tools/internal/shelltext"
	"strings"
)

var readOnly = set("list", "get_app_container", "listapps", "appinfo", "getenv", "help")

func set(values ...string) map[string]bool {
	r := map[string]bool{}
	for _, v := range values {
		r[v] = true
	}
	return r
}

// DirectOperations は、文面がprogram（simctlかaxe）を直接呼んで端末に送る命令を返す。
func DirectOperations(command, program string) []string {
	var result []string
	for _, c := range shelltext.Commands(command, "") {
		words, name := c.Words, c.Name()
		if program == "axe" {
			options := words
			for i, w := range words {
				if w == "--" {
					options = words[:i]
					break
				}
			}
			help := false
			for _, w := range options {
				if w == "--help" || w == "-h" {
					help = true
				}
			}
			if name == "axe" && !help && len(words) > 1 && !set("list-simulators", "list-devices", "help", "--version")[words[1]] {
				result = append(result, words[1])
			}
			continue
		}
		if name == "xcrun" {
			found := false
			for i, w := range words[1:] {
				if filepath.Base(w) == "simctl" {
					words = words[i+1:]
					found = true
					break
				}
			}
			if !found {
				continue
			}
		} else if name != "simctl" {
			continue
		}
		rest := words[1:]
		for len(rest) > 0 && strings.HasPrefix(rest[0], "-") {
			n := 1
			if rest[0] == "--set" {
				n = min(2, len(rest))
			}
			rest = rest[n:]
		}
		if len(rest) > 0 && !readOnly[rest[0]] {
			result = append(result, rest[0])
		}
	}
	return result
}
