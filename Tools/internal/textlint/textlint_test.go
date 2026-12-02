package textlint

import (
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

func TestExistingCases(t *testing.T) {
	rules, err := LoadRules("../../coined-words.json")
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"pause-comma", "coined-words"} {
		data, err := os.ReadFile("testdata/" + name + ".json")
		if err != nil {
			t.Fatal(err)
		}
		var cases map[string][]string
		if err = json.Unmarshal(data, &cases); err != nil {
			t.Fatal(err)
		}
		for kind, lines := range cases {
			for _, line := range lines {
				t.Run(name+"/"+kind+"/"+line, func(t *testing.T) {
					text := line
					if kind == "COMMIT_FLAGGED" || kind == "COMMIT_ALLOWED" {
						text = CommitMessage(text)
					}
					hits := PauseViolations(text)
					if name == "coined-words" {
						hits = CoinedViolations(text, rules)
					}
					want := kind == "FLAGGED" || kind == "COMMIT_FLAGGED"
					if (len(hits) > 0) != want {
						t.Fatalf("hits: %+v", hits)
					}
				})
			}
		}
	}
}
func TestChat(t *testing.T) {
	rules, err := LoadRules("../../coined-words.json")
	if err != nil {
		t.Fatal(err)
	}
	chat, err := ChatRules(rules)
	if err != nil {
		t.Fatal(err)
	}
	for text, want := range map[string]map[string]bool{
		"共通部品の直しを入れました。`知らせ`はコードなので見ない。":                                   {"部品": true, "直し": true},  // coined-words: allow
		"ボタンを押すと読み直す。直し方を書いた。「知らせ」と書かない。「直し」「試し」と同類。この種の問題は2種ある。下の部品を隠した。": {},                        // coined-words: allow
		"「共通部品」を使います。「結果の知らせ」にあります。":                                       {"部品": true, "知らせ": true}, // coined-words: allow
		"修正しました。":        {},
		"予約の書き直しをやめました。": {"書き直し": true}, // coined-words: allow
	} {
		if got := ChatViolations(text, chat); !reflect.DeepEqual(got, want) {
			t.Fatalf("%s: %v", text, got)
		}
	}
	path := filepath.Join(t.TempDir(), "session.jsonl")
	log := `{"type":"assistant","uuid":"a","timestamp":"2026-11-03T00:00:00.500Z","message":{"content":[{"type":"text","text":"修正しました。"}],"stop_reason":"end_turn"}}
{"type":"user","message":{"content":"Stop hook feedback"}}
{"type":"user","isMeta":true,"message":{"content":"[Image]"}}
{"type":"user","message":{"content":"ok"}}
{"type":"assistant","uuid":"b","timestamp":"2026-11-03T00:00:01Z","message":{"content":"途中","stop_reason":"tool_use"}}
{"type":"user","message":{"content":"続けて"}}
`
	if err = os.WriteFile(path, []byte(log), 0600); err != nil {
		t.Fatal(err)
	}
	for _, at := range []string{"2026-11-03T00:00:00Z", "2026-11-03T09:00:00+09:00", "2026-11-03T00:00:00"} {
		total, _, err := ReplyRates([]string{path, path}, at, chat)
		if err != nil || total != (Counts{After: 1}) {
			t.Fatalf("%+v %v", total, err)
		}
	}
}
