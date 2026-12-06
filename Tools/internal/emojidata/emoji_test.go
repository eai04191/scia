package emojidata

import (
	"fmt"
	"reflect"
	"testing"
)

func TestBuild(t *testing.T) {
	text := "# group: People & Body\n1F44D ; fully-qualified # 👍 E0.6 thumbs up\n1F44D ; unqualified # 👍 E0.6 thumbs up\n"
	for i, name := range toneNames {
		text += fmt.Sprintf("1F44D %X ; fully-qualified # 👍 E1.0 thumbs up: %s\n", 0x1f3fb+i, name)
	}
	text += "# group: Symbols\n2764 FE0F ; fully-qualified # ❤️ E0.6 red heart\n# group: Component\n1F9B0 ; fully-qualified # 🦰 E11.0 red hair\n"
	ja := map[string]Annotation{"👍": {[]string{"いいね"}, []string{"賛成"}}, "❤": {[]string{"ハート"}, []string{"愛"}}}
	d, missing, err := Build(text, ja, nil, map[string][]string{"👍": {"+1"}})
	if err != nil {
		t.Fatal(err)
	}
	if missing != 0 || len(d.Groups) != 2 || d.Groups[0].Key != "People & Body" || len(d.Groups[0].Emojis) != 1 {
		t.Fatalf("%+v %d", d, missing)
	}
	e := d.Groups[0].Emojis[0]
	if len(e.Tones) != 5 || e.Tones[0] != "👍🏻" || !reflect.DeepEqual(e.Keywords, []string{"thumbs up", "賛成"}) || d.Groups[1].Emojis[0].Name != "ハート" {
		t.Fatalf("%+v", d)
	}
}
func TestPairTones(t *testing.T) {
	var entries []entry
	for i := 0; i < 5; i++ {
		entries = append(entries, entry{name: "kiss: " + toneNames[i], emoji: fmt.Sprint(i, i), toned: true})
		for j := 0; j < 5; j++ {
			if i != j {
				entries = append(entries, entry{name: "kiss: person, person, " + toneNames[i] + ", " + toneNames[j], emoji: fmt.Sprint(i, j), toned: true})
			}
		}
	}
	v, err := variants(entries)
	if err != nil || len(v["kiss"]) != 25 || v["kiss"][7] != fmt.Sprint(1, 2) {
		t.Fatalf("%v %v", v, err)
	}
}
