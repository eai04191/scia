package emojidata

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"scia.tools/internal/tool"
	"sort"
	"strconv"
	"strings"
)

const unicodeVersion = "17.0"
const cldrVersion = "48.2.3"
const gemojiVersion = "v4.1.0"

var groupTitles = map[string]string{"Smileys & Emotion": "顔と感情", "People & Body": "人と体", "Animals & Nature": "動物と自然", "Food & Drink": "食べ物と飲み物", "Travel & Places": "旅行と場所", "Activities": "活動", "Objects": "物", "Symbols": "記号", "Flags": "旗"}
var toneNames = []string{"light skin tone", "medium-light skin tone", "medium skin tone", "medium-dark skin tone", "dark skin tone"}

type Annotation struct {
	TTS     []string `json:"tts"`
	Default []string `json:"default"`
}
type Emoji struct {
	Emoji    string   `json:"e"`
	Name     string   `json:"n"`
	English  string   `json:"en"`
	Keywords []string `json:"k"`
	Version  string   `json:"v"`
	Aliases  []string `json:"s,omitempty"`
	Tones    []string `json:"t,omitempty"`
}
type Group struct {
	Title  string  `json:"title"`
	Emojis []Emoji `json:"emojis"`
}
type Data struct {
	Unicode string  `json:"unicode"`
	CLDR    string  `json:"cldr"`
	Gemoji  string  `json:"gemoji"`
	Groups  []Group `json:"groups"`
}
type entry struct {
	emoji, name, version, group string
	toned                       bool
}

func parse(text string) ([]entry, error) {
	var out []entry
	group := ""
	for _, line := range strings.Split(text, "\n") {
		if strings.HasPrefix(line, "# group: ") {
			group = strings.TrimSpace(strings.TrimPrefix(line, "# group: "))
			continue
		}
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		fields, comment, ok := strings.Cut(line, "#")
		if !ok {
			continue
		}
		codepoints, status, _ := strings.Cut(fields, ";")
		if strings.TrimSpace(status) != "fully-qualified" {
			continue
		}
		var runes []rune
		toned := false
		for _, cp := range strings.Fields(codepoints) {
			n, err := strconv.ParseInt(cp, 16, 32)
			if err != nil {
				return nil, err
			}
			if n < 0 || n > 0x10ffff {
				return nil, fmt.Errorf("invalid codepoint: %s", cp)
			}
			runes = append(runes, rune(n))
			if n >= 0x1f3fb && n <= 0x1f3ff {
				toned = true
			}
		}
		parts := strings.SplitN(strings.TrimSpace(comment), " ", 3)
		if len(parts) != 3 {
			return nil, fmt.Errorf("invalid emoji comment: %s", comment)
		}
		out = append(out, entry{string(runes), parts[2], strings.TrimPrefix(parts[1], "E"), group, toned})
	}
	return out, nil
}
func variants(entries []entry) (map[string][]string, error) {
	found := map[string]map[string]string{}
	for _, e := range entries {
		if !e.toned {
			continue
		}
		head, rest, _ := strings.Cut(e.name, ": ")
		var tones, others []string
		for _, part := range strings.Split(rest, ", ") {
			tone := -1
			for i, name := range toneNames {
				if part == name {
					tone = i
				}
			}
			if tone >= 0 {
				tones = append(tones, strconv.Itoa(tone))
			} else {
				others = append(others, part)
			}
		}
		base := head
		if len(others) > 0 {
			base += ": " + strings.Join(others, ", ")
		}
		if base == "kiss: person, person" {
			base = "kiss"
		}
		if base == "couple with heart: person, person" {
			base = "couple with heart"
		}
		if found[base] == nil {
			found[base] = map[string]string{}
		}
		found[base][strings.Join(tones, ",")] = e.emoji
	}
	out := map[string][]string{}
	for base, byTones := range found {
		pair := false
		for key := range byTones {
			if len(key) != 1 {
				pair = true
			}
		}
		var keys []string
		if pair {
			for first := 0; first < 5; first++ {
				for second := 0; second < 5; second++ {
					key := strconv.Itoa(first)
					if first != second {
						key += "," + strconv.Itoa(second)
					}
					keys = append(keys, key)
				}
			}
		} else {
			keys = []string{"0", "1", "2", "3", "4"}
		}
		for _, key := range keys {
			v, ok := byTones[key]
			if !ok {
				return nil, fmt.Errorf("missing skin tone %s: %s", base, key)
			}
			out[base] = append(out[base], v)
		}
	}
	return out, nil
}
func lookup(table map[string]Annotation, emoji string) (Annotation, bool) {
	if a, ok := table[emoji]; ok {
		return a, true
	}
	a, ok := table[strings.ReplaceAll(emoji, "\ufe0f", "")]
	return a, ok
}
func Build(text string, ja, en map[string]Annotation, aliases map[string][]string) (Data, int, error) {
	data := Data{unicodeVersion, cldrVersion, gemojiVersion, []Group{}}
	entries, err := parse(text)
	if err != nil {
		return data, 0, err
	}
	tones, err := variants(entries)
	if err != nil {
		return data, 0, err
	}
	group := ""
	current := -1
	missing := 0
	for _, e := range entries {
		if e.group != group {
			group = e.group
			current = -1
			if title, ok := groupTitles[group]; ok {
				data.Groups = append(data.Groups, Group{title, []Emoji{}})
				current = len(data.Groups) - 1
			}
		}
		if current < 0 || e.toned {
			continue
		}
		j, ok := lookup(ja, e.emoji)
		if !ok {
			missing++
		}
		english, _ := lookup(en, e.emoji)
		name := e.name
		if len(j.TTS) > 0 {
			name = j.TTS[0]
		}
		keywords := map[string]bool{e.name: true}
		for _, terms := range [][]string{j.Default, english.Default} {
			for _, k := range terms {
				keywords[k] = true
			}
		}
		var sorted []string
		for k := range keywords {
			sorted = append(sorted, k)
		}
		sort.Strings(sorted)
		item := Emoji{e.emoji, name, e.name, sorted, e.version, aliases[strings.ReplaceAll(e.emoji, "\ufe0f", "")], tones[e.name]}
		delete(tones, e.name)
		data.Groups[current].Emojis = append(data.Groups[current].Emojis, item)
	}
	if len(tones) > 0 {
		var names []string
		for n := range tones {
			names = append(names, n)
		}
		sort.Strings(names)
		return data, missing, fmt.Errorf("肌の色の変化形の元の絵文字が見つからない: %v", names)
	}
	return data, missing, nil
}
func annotations(locale string) (map[string]Annotation, error) {
	base := "https://raw.githubusercontent.com/unicode-org/cldr-json/" + cldrVersion + "/cldr-json"
	result := map[string]Annotation{}
	for _, part := range [][2]string{{"cldr-annotations-derived-full/annotationsDerived", "annotationsDerived"}, {"cldr-annotations-full/annotations", "annotations"}} {
		data, err := tool.Fetch(base + "/" + part[0] + "/" + locale + "/annotations.json")
		if err != nil {
			return nil, err
		}
		var doc map[string]struct {
			Annotations map[string]Annotation `json:"annotations"`
		}
		if err = json.Unmarshal(data, &doc); err != nil {
			return nil, err
		}
		for k, v := range doc[part[1]].Annotations {
			result[k] = v
		}
	}
	return result, nil
}
func Run(args []string) error {
	ja, err := annotations("ja")
	if err != nil {
		return err
	}
	en, err := annotations("en")
	if err != nil {
		return err
	}
	raw, err := tool.Fetch("https://raw.githubusercontent.com/github/gemoji/" + gemojiVersion + "/db/emoji.json")
	if err != nil {
		return err
	}
	var shortcodes []struct {
		Emoji   string
		Aliases []string
	}
	if err = json.Unmarshal(raw, &shortcodes); err != nil {
		return err
	}
	aliases := map[string][]string{}
	for _, e := range shortcodes {
		aliases[strings.ReplaceAll(e.Emoji, "\ufe0f", "")] = e.Aliases
	}
	text, err := tool.Fetch("https://www.unicode.org/Public/" + unicodeVersion + ".0/emoji/emoji-test.txt")
	if err != nil {
		return err
	}
	data, missing, err := Build(string(text), ja, en, aliases)
	if err != nil {
		return err
	}
	output := "Packages/SciaCore/Sources/SciaCore/EmojiPalette/Resources/standard-emoji.json"
	if err = os.MkdirAll(filepath.Dir(output), 0755); err != nil {
		return err
	}
	f, err := os.Create(output)
	if err != nil {
		return err
	}
	encoder := json.NewEncoder(f)
	encoder.SetEscapeHTML(false)
	err = encoder.Encode(data)
	closeErr := f.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	count := 0
	for _, g := range data.Groups {
		count += len(g.Emojis)
	}
	fmt.Printf("%s: %d emoji in %d groups, %d without Japanese annotations\n", output, count, len(data.Groups), missing)
	return nil
}
