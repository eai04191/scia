package guards

import (
	"fmt"
	"path/filepath"
	"regexp"
	"strings"
	"unicode"
)

var wrappers = set("env", "sudo", "time", "nohup", "command", "exec", "xargs", "caffeinate")
var shells = set("bash", "sh", "zsh")
var control = set("if", "then", "elif", "else", "while", "until", "do", "!", "{")
var readOnly = set("list", "get_app_container", "listapps", "appinfo", "getenv", "help")
var assignment = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*=.*$`)
var shellCommand = regexp.MustCompile(`^-[a-zA-Z]*c[a-zA-Z]*$`)

func set(values ...string) map[string]bool {
	r := map[string]bool{}
	for _, v := range values {
		r[v] = true
	}
	return r
}
func tokens(command string) ([]string, error) {
	command = strings.ReplaceAll(strings.ReplaceAll(command, "\\\n", " "), "\n", " ; ")
	r := []rune(command)
	var out []string
	var word []rune
	started := false
	var quote rune
	flush := func() {
		if started {
			out = append(out, string(word))
			word = nil
			started = false
		}
	}
	for i := 0; i < len(r); i++ {
		c := r[i]
		if quote != 0 {
			if c == quote {
				quote = 0
				continue
			}
			if c == '\\' && quote == '"' {
				if i+1 == len(r) {
					return nil, fmt.Errorf("unfinished escape")
				}
				i++
				if r[i] != '"' && r[i] != '\\' {
					word = append(word, '\\')
				}
				word = append(word, r[i])
				continue
			}
			word = append(word, c)
			continue
		}
		if c == '\'' || c == '"' {
			quote = c
			started = true
			continue
		}
		if c == '\\' {
			if i+1 == len(r) {
				return nil, fmt.Errorf("unfinished escape")
			}
			i++
			word = append(word, r[i])
			started = true
			continue
		}
		if c == '#' {
			break
		}
		if unicode.IsSpace(c) {
			flush()
			continue
		}
		if strings.ContainsRune("();<>|&", c) {
			flush()
			start := i
			for i+1 < len(r) && strings.ContainsRune("();<>|&", r[i+1]) {
				i++
			}
			out = append(out, string(r[start:i+1]))
			continue
		}
		word = append(word, c)
		started = true
	}
	if quote != 0 {
		return nil, fmt.Errorf("unfinished quote")
	}
	flush()
	return out, nil
}
func stripped(words []string) []string {
	for len(words) > 0 && (control[words[0]] || assignment.MatchString(words[0]) || wrappers[filepath.Base(words[0])] || (strings.HasPrefix(words[0], "-") && len(words) > 1)) {
		words = words[1:]
	}
	return words
}
func segments(command string) ([][]string, error) {
	ts, err := tokens(command)
	if err != nil {
		return nil, err
	}
	var out [][]string
	var segment []string
	for _, token := range append(ts, ";") {
		if token != "" && strings.Trim(token, "();<>|&") == "" {
			if len(segment) > 0 {
				out = append(out, segment)
				segment = nil
			}
		} else {
			segment = append(segment, token)
		}
	}
	return out, nil
}
func DirectOperations(command, program string) []string {
	segments, err := segments(command)
	if err != nil {
		if strings.Contains(command, program) {
			return []string{"?"}
		}
		return nil
	}
	var result []string
	for _, words := range segments {
		words = stripped(words)
		if len(words) == 0 {
			continue
		}
		name := filepath.Base(words[0])
		if shells[name] {
			for i, w := range words[1:] {
				if shellCommand.MatchString(w) && i+2 < len(words) {
					result = append(result, DirectOperations(words[i+2], program)...)
					break
				}
			}
			continue
		}
		if name == "eval" {
			result = append(result, DirectOperations(strings.Join(words[1:], " "), program)...)
			continue
		}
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
func ExecutedCommands(command string) [][]string {
	segments, err := segments(command)
	if err != nil {
		return nil
	}
	var result [][]string
	for _, words := range segments {
		words = stripped(words)
		if len(words) == 0 {
			continue
		}
		name := filepath.Base(words[0])
		if shells[name] {
			for i, w := range words[1:] {
				if shellCommand.MatchString(w) && i+2 < len(words) {
					result = append(result, ExecutedCommands(words[i+2])...)
					break
				}
			}
		} else if name == "eval" {
			result = append(result, ExecutedCommands(strings.Join(words[1:], " "))...)
		} else {
			result = append(result, words)
		}
	}
	return result
}
