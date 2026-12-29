package guards

import (
	"path/filepath"
	"regexp"
	"scia.tools/internal/shelltext"
	"slices"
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

var agentDevice = regexp.MustCompile(`^agent-device(-launcher)?(\.[a-z]+|@.+)?$`)

// agentDeviceArguments は、agent-deviceを走らせるコマンドなら、それに渡す引数を返す。T3 Codeが返すコマンドは、同梱のNode.jsでスクリプトを走らせる形のことがある。
func agentDeviceArguments(c shelltext.Command) ([]string, bool) {
	runs := set("node", "npx", "npm", "pnpm", "pnpx", "yarn", "bun", "bunx")[c.Name()] || strings.HasPrefix(c.Name(), "T3 Code")
	for i, w := range c.Words {
		if agentDevice.MatchString(filepath.Base(w)) {
			return c.Words[i+1:], true
		}
		if i == 0 && !runs || i > 0 && !strings.HasPrefix(w, "-") && !set("dlx", "exec", "x")[w] {
			break
		}
	}
	return nil, false
}

// asks は、wordsが照会のオプションを渡しているかを返す。--のあとは、端末に入力する文字なので見ない。
func asks(words []string, options ...string) bool {
	if end := slices.Index(words, "--"); end >= 0 {
		words = words[:end]
	}
	return slices.ContainsFunc(words, func(w string) bool { return slices.Contains(options, w) })
}

// DirectOperations は、文面がprogram（simctlかaxeかagent-device）を直接呼んで端末に送る命令を返す。
func DirectOperations(command, program string) []string {
	var result []string
	for _, c := range shelltext.Commands(command, "") {
		words, name := c.Words, c.Name()
		if program == "agent-device" {
			arguments, found := agentDeviceArguments(c)
			if found && len(arguments) > 0 && arguments[0] != "help" && !asks(arguments, "--help", "-h", "--version") {
				result = append(result, program)
			}
			continue
		}
		if program == "axe" {
			if name == "axe" && !asks(words, "--help", "-h") && len(words) > 1 && !set("list-simulators", "list-devices", "help", "--version")[words[1]] {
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
