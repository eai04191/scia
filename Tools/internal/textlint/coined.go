package textlint

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"scia.tools/internal/regex"
	"strings"
)

type ruleData struct {
	Name        string   `json:"name"`
	Pattern     string   `json:"pattern"`
	Replacement string   `json:"replacement"`
	Allowed     []string `json:"allowed"`
	Display     string   `json:"display"`
}
type Rule struct {
	data              ruleData
	pattern, anywhere regex.Pattern
	allowed           []regex.Pattern
}

func LoadRules(path string) ([]Rule, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var items []ruleData
	d := json.NewDecoder(bytes.NewReader(data))
	d.DisallowUnknownFields()
	if err = d.Decode(&items); err != nil {
		return nil, err
	}
	var rules []Rule
	for _, item := range items {
		r := Rule{data: item}
		r.pattern, err = regex.Compile(item.Pattern)
		if err != nil {
			return nil, fmt.Errorf("%s: %w", item.Name, err)
		}
		r.anywhere, err = regex.Compile("(?m)" + item.Pattern)
		if err != nil {
			return nil, err
		}
		for _, p := range item.Allowed {
			a, err := regex.Compile(p)
			if err != nil {
				return nil, err
			}
			r.allowed = append(r.allowed, a)
		}
		rules = append(rules, r)
	}
	return rules, nil
}
func CoinedViolations(text string, rules []Rule) []Hit {
	var active []Rule
	for _, r := range rules {
		if r.anywhere.Has(text) {
			active = append(active, r)
		}
	}
	var hits []Hit
	for i, line := range strings.Split(text, "\n") {
		if strings.Contains(line, "coined-words: allow") {
			continue
		}
		for _, r := range active {
			matches := r.pattern.Find(line)
			if len(matches) == 0 {
				continue
			}
			var spans []regex.Match
			for _, a := range r.allowed {
				spans = append(spans, a.Find(line)...)
			}
			for _, m := range matches {
				allowed := false
				for _, span := range spans {
					if span.Start <= m.Start && m.Start < span.End {
						allowed = true
						break
					}
				}
				if !allowed {
					hits = append(hits, Hit{i + 1, m.Start + 1, m.Text, r.data.Name, r.data.Replacement})
				}
			}
		}
	}
	return hits
}

var chatNames = []string{"知らせ", "直し", "試し", "画面の移り変わり", "種", "根", "窓", "島", "節", "木", "束", "写す", "像", "格子", "部品", "確かめ", "書き直し"} // coined-words: allow
var mention = regex.MustCompile(`(?:「[^」]{1,8}」){2,}|「[^」]{1,8}」(?=という(?:語|言葉|表現|言い方|書き方)|と(?:書|呼|言)|を(?:禁|使わ|「)|は(?:禁止|造語)|も(?:禁止|同)|(?:→|ではなく|でなく))`)
var codeBlock = regex.MustCompile("```[\\s\\S]*?```")
var inlineCode = regex.MustCompile("`[^`\\n]*`")

func ChatRules(rules []Rule) ([]Rule, error) {
	var chat []Rule
	for _, r := range rules {
		for _, name := range chatNames {
			if r.data.Name == name {
				if name == "種" {
					r.allowed = append(append([]regex.Pattern{}, r.allowed...), regex.MustCompile(`[こそあど]の種`), regex.MustCompile(`\d+種`))
				}
				chat = append(chat, r)
			}
		}
	}
	if len(chat) != len(chatNames) {
		return nil, fmt.Errorf("会話の規則の名前がRULESにない")
	}
	return chat, nil
}
func ChatViolations(text string, rules []Rule) map[string]bool {
	text = mention.Replace(inlineCode.Replace(codeBlock.Replace(text, " "), " "), "「」")
	result := map[string]bool{}
	for _, h := range CoinedViolations(text, rules) {
		result[h.Rule] = true
	}
	return result
}
