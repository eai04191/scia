package regex

import "github.com/dlclark/regexp2/v2"

type Pattern struct{ re *regexp2.Regexp }
type Match struct {
	Start, End int
	Text       string
}

func Compile(s string) (Pattern, error) { r, e := regexp2.Compile(s); return Pattern{r}, e }
func MustCompile(s string) Pattern {
	r, e := Compile(s)
	if e != nil {
		panic(e)
	}
	return r
}
func (p Pattern) Find(s string) []Match {
	var out []Match
	m, e := p.re.FindStringMatch(s)
	if e != nil {
		panic(e)
	}
	for m != nil {
		out = append(out, Match{m.RuneIndex, m.RuneIndex + m.RuneLength, m.String()})
		m, e = p.re.FindNextMatch(m)
		if e != nil {
			panic(e)
		}
	}
	return out
}
func (p Pattern) Has(s string) bool {
	ok, e := p.re.MatchString(s)
	if e != nil {
		panic(e)
	}
	return ok
}
func (p Pattern) Replace(s, replacement string) string {
	out, e := p.re.Replace(s, replacement, -1, -1)
	if e != nil {
		panic(e)
	}
	return out
}
