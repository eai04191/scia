package textlint

import (
	"fmt"
	"os"
	"path/filepath"
	"scia.tools/internal/transcript"
	"strings"
	"time"
)

type Counts struct{ Before, After int }

func parseTime(s string) (time.Time, error) {
	for _, format := range []string{time.RFC3339Nano, "2006-01-02T15:04:05.999999999", "2006-01-02 15:04:05.999999999", "2006-01-02"} {
		if t, err := time.Parse(format, s); err == nil {
			return t, nil
		}
	}
	return time.Time{}, fmt.Errorf("invalid ISO 8601 date: %s", s)
}
func ReplyRates(paths []string, at string, rules []Rule) (Counts, map[string]Counts, error) {
	boundary, err := parseTime(at)
	if err != nil {
		return Counts{}, nil, err
	}
	hits := map[string]Counts{}
	for _, r := range rules {
		hits[r.data.Name] = Counts{}
	}
	var total Counts
	seen := map[string]bool{}
	for _, path := range paths {
		entries, err := transcript.Read(path)
		if err != nil {
			return total, nil, err
		}
		var last *transcript.Entry
		for _, e := range entries {
			if e.IsSidechain {
				continue
			}
			text := e.Message.Content.Text("")
			if e.Type == "assistant" {
				if strings.TrimSpace(text) != "" {
					last = nil
					if e.Message.StopReason == "end_turn" {
						copy := e
						last = &copy
					}
				}
			} else if e.Type == "user" && !e.IsMeta && !e.IsCompactSummary {
				skip := text == ""
				for _, prefix := range []string{"<", "Base directory", "This session", "Stop hook"} {
					if strings.HasPrefix(text, prefix) {
						skip = true
					}
				}
				if skip {
					continue
				}
				if last != nil && !seen[last.UUID] && last.Timestamp != "" {
					seen[last.UUID] = true
					stamp, err := parseTime(last.Timestamp)
					if err != nil {
						return total, nil, err
					}
					before := stamp.Before(boundary)
					if before {
						total.Before++
					} else {
						total.After++
					}
					for name := range ChatViolations(last.Message.Content.Text(""), rules) {
						c := hits[name]
						if before {
							c.Before++
						} else {
							c.After++
						}
						hits[name] = c
					}
				}
				last = nil
			}
		}
	}
	return total, hits, nil
}
func PrintReplyRates(at string, rules []Rule) error {
	chat, err := ChatRules(rules)
	if err != nil {
		return err
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	paths, err := filepath.Glob(filepath.Join(home, ".claude/projects/*scia*/*.jsonl"))
	if err != nil {
		return err
	}
	total, hits, err := ReplyRates(paths, at, chat)
	if err != nil {
		return err
	}
	fmt.Printf("最終応答: %sより前 %d、後 %d\n", at, total.Before, total.After)
	for _, r := range chat {
		h := hits[r.data.Name]
		fmt.Printf("%s\t前 %.1f%%\t後 %.1f%%\n", r.data.Name, 100*float64(h.Before)/float64(max(1, total.Before)), 100*float64(h.After)/float64(max(1, total.After)))
	}
	return nil
}
