package scenarioui

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"scia.tools/internal/tool"
	"strings"
)

type Node struct {
	Label    *string         `json:"AXLabel"`
	Value    *string         `json:"AXValue"`
	Type     string          `json:"type"`
	Children json.RawMessage `json:"children"`
}

func Nodes(data []byte) ([]Node, error) {
	var value any
	if err := json.Unmarshal(data, &value); err != nil {
		return nil, err
	}
	var out []Node
	var walk func(any) error
	walk = func(v any) error {
		switch v := v.(type) {
		case []any:
			for _, child := range v {
				if err := walk(child); err != nil {
					return err
				}
			}
		case map[string]any:
			b, err := json.Marshal(v)
			if err != nil {
				return err
			}
			var n Node
			if err = json.Unmarshal(b, &n); err != nil {
				return err
			}
			out = append(out, n)
			return walk(v["children"])
		}
		return nil
	}
	return out, walk(value)
}
func Query(data []byte, args []string) (string, int) {
	nodes, err := Nodes(data)
	if err != nil {
		return "", 1
	}
	if len(args) == 0 {
		return "", 2
	}
	switch args[0] {
	case "label":
		if len(nodes) > 0 && nodes[0].Label != nil {
			return *nodes[0].Label + "\n", 0
		}
		return "\n", 0
	case "has", "contains":
		if len(args) < 2 {
			return "", 2
		}
		for _, n := range nodes {
			if args[0] == "contains" {
				label := ""
				if n.Label != nil {
					label = *n.Label
				}
				if strings.Contains(label, args[1]) {
					return "", 0
				}
			} else if ((n.Label != nil && *n.Label == args[1]) || (n.Value != nil && *n.Value == args[1])) && (len(args) < 3 || n.Type == args[2]) {
				return "", 0
			}
		}
		return "", 1
	}
	return "", 2
}
func Run(args []string) error {
	data, err := io.ReadAll(os.Stdin)
	if err != nil {
		return err
	}
	out, code := Query(data, args)
	fmt.Print(out)
	if code != 0 {
		return tool.ExitCode(code)
	}
	return nil
}
