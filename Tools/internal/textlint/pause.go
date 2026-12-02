package textlint

import (
	"scia.tools/internal/regex"
	"strings"
	"unicode"
)

type Hit struct {
	Line, Column             int
	Topic, Rule, Replacement string
}

var lead = regex.MustCompile(`^(?:\s*(?:[-*+]|\d+[.)])\s+|\s*#+\s+|\s*>\s*)?(?:\[[ xX]\]\s+)?(?:\*\*|__)?`)
var demonstrative = regex.MustCompile(`^(?:それ|これ|あれ|そこ|ここ|こちら|そちら|どれ|どこ)$`)
var frame = regex.MustCompile(`(?:場合|とき|時|際|あと|後|うち|ため|前|間|限り|以上|以降|以前|直後|直前|途中|最中|なら|たら|れば)(?:に|で)?$`)
var clause = regex.MustCompile(`[^、]が|[^でにとて]は(?!$)`)
var teForm = regex.MustCompile(`[てで]$`)
var fenceRE = regex.MustCompile("^\\s*(`{3,}|~{3,})")
var prefix = regex.MustCompile(`^(?:(?:fixup|squash|amend)! )*(?:[a-z]+(?:\([^)]*\))?!?: )?`)

func mask(line string) string {
	quotes := map[rune]rune{'「': '」', '『': '』', '“': '”', '（': '）', '(': ')', '`': '`', '[': ']'}
	var out, stack []rune
	for _, r := range line {
		if len(stack) > 0 && r == stack[len(stack)-1] {
			stack = stack[:len(stack)-1]
			out = append(out, r)
			continue
		}
		if close, ok := quotes[r]; ok && !(r == '`' && len(stack) > 0 && stack[len(stack)-1] != '`') {
			out = append(out, r)
			stack = append(stack, close)
			continue
		}
		if len(stack) > 0 {
			out = append(out, '〇')
		} else {
			out = append(out, r)
		}
	}
	return string(out)
}
func nextSubject(after string) bool {
	r := []rune(after)
	if len(r) > 12 {
		r = r[:12]
	}
	for i, c := range r {
		if c != 'が' && c != 'は' {
			continue
		}
		if i == 0 || strings.ContainsRune("、をにへとのやかでてもだ", r[i-1]) {
			continue
		}
		if c == 'が' && strings.ContainsRune("たるいだす", r[i-1]) {
			continue
		}
		return true
	}
	return false
}
func pauseHits(line string) []Hit {
	plain := []rune(mask(line))
	start := lead.Find(string(plain))[0].End
	var found []Hit
	for start < len(plain) {
		end := start
		for end < len(plain) {
			end++
			if strings.ContainsRune("。！？!?", plain[end-1]) {
				break
			}
		}
		body := plain[start:end]
		base := start
		start = end
		for len(body) > 0 && strings.ContainsRune(" 　*", body[0]) {
			body = body[1:]
			base++
		}
		comma := -1
		for i, r := range body {
			if r == '、' {
				comma = i
				break
			}
		}
		if comma <= 0 {
			continue
		}
		topic := strings.TrimRight(string(body[:comma]), "*_")
		particle := ""
		for _, p := range []string{"では", "には", "とは", "は", "も"} {
			if strings.HasSuffix(topic, p) {
				particle = p
				break
			}
		}
		if particle == "" {
			continue
		}
		head := strings.TrimSuffix(topic, particle)
		if strings.TrimSpace(head) == "" {
			continue
		}
		length := 0
		for _, r := range topic {
			if !unicode.IsSpace(r) {
				length++
			}
		}
		if length > 12+len([]rune(particle)) || demonstrative.Has(head) || (teForm.Has(head) && (particle == "は" || particle == "も")) || (frame.Has(head) && length > 7) || clause.Has(head) {
			continue
		}
		rest := string(body[comma+1:])
		if nextSubject(rest) || regex.MustCompile(`[^\s、。]`+particle+`、`).Has(rest) {
			continue
		}
		if particle == "も" && (regex.MustCompile(`[^最]も(?!の)`).Has(head) || regex.MustCompile(`[^\s、。最]も(?!の)`).Has(strings.SplitN(rest, "、", 2)[0])) {
			continue
		}
		rr, pr := []rune(rest), []rune(particle)
		if len(rr) > 0 && rr[0] == pr[len(pr)-1] {
			continue
		}
		original := []rune(line)
		found = append(found, Hit{Column: base + comma - len(pr) + 1, Topic: string(original[base : base+comma+1])})
	}
	return found
}
func maskComments(line string, in bool) (string, bool) {
	r := []rune(line)
	for i := 0; i < len(r); {
		if in {
			end := strings.Index(string(r[i:]), "-->")
			stop := len(r)
			if end >= 0 {
				stop = i + len([]rune(string(r[i:])[:end])) + 3
			}
			for j := i; j < stop; j++ {
				r[j] = '〇'
			}
			i = stop
			in = end < 0
		} else {
			tail := string(r[i:])
			start := strings.Index(tail, "<!--")
			if start < 0 {
				break
			}
			i += len([]rune(tail[:start]))
			in = true
		}
	}
	return string(r), in
}
func PauseViolations(text string) []Hit {
	var hits []Hit
	fence := ""
	comment := false
	for i, line := range strings.Split(text, "\n") {
		m := fenceRE.Find(line)
		if fence != "" {
			if len(m) > 0 {
				f := strings.TrimSpace(m[0].Text)
				if f[0] == fence[0] && len(f) >= len(fence) && strings.TrimSpace(string([]rune(line)[m[0].End:])) == "" {
					fence = ""
				}
			}
			continue
		}
		if len(m) > 0 {
			fence = strings.TrimSpace(m[0].Text)
			continue
		}
		var visible string
		visible, comment = maskComments(line, comment)
		if strings.Contains(line, "pause-comma: allow") {
			continue
		}
		for _, h := range pauseHits(visible) {
			h.Line = i + 1
			hits = append(hits, h)
		}
	}
	return hits
}
func CommitMessage(text string) string {
	lines := strings.Split(text, "\n")
	cut := false
	for i, line := range lines {
		if strings.HasPrefix(line, "#") && strings.Contains(line, "------------------------ >8 ------------------------") {
			cut = true
		}
		if cut || strings.HasPrefix(line, "#") {
			lines[i] = ""
		}
	}
	count := 1
	for i, line := range lines {
		if strings.TrimSpace(line) == "" {
			continue
		}
		m := prefix.Find(line)[0]
		if strings.Contains(m.Text, "amend! ") {
			count = 2
		}
		lines[i] = strings.Repeat(" ", m.End) + string([]rune(line)[m.End:])
		count--
		if count == 0 {
			break
		}
	}
	return strings.Join(lines, "\n")
}
