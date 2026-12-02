package transcript

import (
	"bufio"
	"encoding/json"
	"io"
	"os"
	"strings"
)

type Item struct {
	Type      string                     `json:"type"`
	Text      string                     `json:"text"`
	Name      string                     `json:"name"`
	ID        string                     `json:"id"`
	Input     map[string]json.RawMessage `json:"input"`
	ToolUseID string                     `json:"tool_use_id"`
	IsError   bool                       `json:"is_error"`
	Content   json.RawMessage            `json:"content"`
}
type Content struct {
	String *string
	Items  []Item
}

func (c *Content) UnmarshalJSON(data []byte) error {
	if string(data) == "null" {
		return nil
	}
	if len(data) > 0 && data[0] == '"' {
		var s string
		if err := json.Unmarshal(data, &s); err != nil {
			return err
		}
		c.String = &s
		return nil
	}
	return json.Unmarshal(data, &c.Items)
}
func (c Content) Text(separator string) string {
	if c.String != nil {
		return *c.String
	}
	var texts []string
	for _, i := range c.Items {
		if i.Type == "text" {
			texts = append(texts, i.Text)
		}
	}
	return strings.Join(texts, separator)
}

type Entry struct {
	Type             string `json:"type"`
	UUID             string `json:"uuid"`
	Timestamp        string `json:"timestamp"`
	IsMeta           bool   `json:"isMeta"`
	IsSidechain      bool   `json:"isSidechain"`
	IsCompactSummary bool   `json:"isCompactSummary"`
	Message          struct {
		Content    Content `json:"content"`
		StopReason string  `json:"stop_reason"`
	} `json:"message"`
	Raw json.RawMessage `json:"-"`
}

func Read(path string) ([]Entry, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	reader := bufio.NewReader(f)
	var entries []Entry
	for {
		line, err := reader.ReadBytes('\n')
		var e Entry
		if json.Unmarshal(line, &e) == nil {
			e.Raw = append([]byte{}, line...)
			entries = append(entries, e)
		}
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, err
		}
	}
	return entries, nil
}
func String(input map[string]json.RawMessage, key string) string {
	var s string
	_ = json.Unmarshal(input[key], &s)
	return s
}
func Bool(input map[string]json.RawMessage, key string) bool {
	var b bool
	_ = json.Unmarshal(input[key], &b)
	return b
}

func (e *Entry) UnmarshalJSON(data []byte) error {
	type plain Entry
	var value plain
	if err := json.Unmarshal(data, &value); err != nil {
		return err
	}
	*e = Entry(value)
	e.Raw = append([]byte{}, data...)
	return nil
}
