package guards

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"scia.tools/internal/shelltext"
	"scia.tools/internal/tool"
	"scia.tools/internal/transcript"
	"slices"
	"strings"
)

const marker = "画像を添えて報告する"

var imageSuffixes = set(".png", ".jpg", ".jpeg", ".heic", ".gif", ".mov", ".mp4")
var editTools = set("Edit", "Write", "MultiEdit")
var simulatorActions = set("launch", "tap", "swipe", "touch_path", "touch2_path", "text", "button", "press_key", "set_appearance", "set_keyboard", "open_url", "rotate", "set_posture")
var ctlOperations = set("openurl", "launch", "ui", "io")
var axeReadOnly = set("describe-ui", "displays")
var recording = regexp.MustCompile("/[^\\s`'\"()]+\\.(?:mov|mp4)\\b")
var markdownImage = regexp.MustCompile(`(?i)!\[[^\]]*\]\([^)]+\.(?:png|jpe?g|heic|gif)\)`)
var noImage = regexp.MustCompile(`(?m)^[ \t>*_-]*画像なし[*_]*[:：][*_ \t]*[^\s*_]`)

func operates(command string) bool {
	for _, c := range shelltext.Commands(command, "") {
		words := c.Words
		if len(words) < 3 || filepath.Base(words[0]) != "run" || words[1] != "sim" {
			continue
		}
		rest := words[2:]
		if rest[0] == "open" || (rest[0] == "axe" && len(rest) > 2 && !axeReadOnly[rest[2]]) || (rest[0] == "ctl" && len(rest) > 2 && ctlOperations[rest[2]]) {
			return true
		}
	}
	return false
}
func edits(command string) bool {
	for _, c := range shelltext.Commands(command, "") {
		words, name := c.Words, c.Name()
		if name != "sed" && name != "perl" {
			continue
		}
		inPlace, source := false, false
		for _, w := range words[1:] {
			if regexp.MustCompile(`^-[a-zA-Z]*i.*`).MatchString(w) {
				inPlace = true
			}
			if strings.Contains(w, "App/Sources/") {
				source = true
			}
		}
		if inPlace && source {
			return true
		}
	}
	return false
}
func TurnStart(e transcript.Entry) bool {
	if e.Type != "user" || e.IsMeta || e.IsSidechain || e.IsCompactSummary {
		return false
	}
	c := e.Message.Content
	if c.String == nil {
		allResults := true
		for _, i := range c.Items {
			if i.Type != "tool_result" {
				allResults = false
			}
		}
		if allResults {
			return false
		}
	}
	text := strings.TrimLeft(c.Text(" "), " \t\n\r")
	for _, p := range []string{"<task-notification", "<side-sessions-event", "<ci-monitor-event", "This session is being continued"} {
		if strings.HasPrefix(text, p) {
			return false
		}
	}
	return true
}
func Turns(entries []transcript.Entry) [][]transcript.Entry {
	var result [][]transcript.Entry
	var current []transcript.Entry
	for _, e := range entries {
		if TurnStart(e) && len(current) > 0 {
			result = append(result, current)
			current = nil
		}
		current = append(current, e)
	}
	if len(current) > 0 {
		result = append(result, current)
	}
	return result
}
func LastTurn(path string) ([]transcript.Entry, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return nil, err
	}
	position := info.Size()
	var rest []byte
	var entries []transcript.Entry
	for {
		size := min(int64(1<<16), position)
		position -= size
		chunk := make([]byte, size)
		if size > 0 {
			if _, err = f.ReadAt(chunk, position); err != nil {
				return nil, err
			}
		}
		lines := bytes.Split(append(chunk, rest...), []byte{'\n'})
		rest = nil
		if position > 0 {
			rest = lines[0]
			lines = lines[1:]
		}
		for i := len(lines) - 1; i >= 0; i-- {
			var e transcript.Entry
			if json.Unmarshal(lines[i], &e) != nil {
				continue
			}
			e.Raw = append([]byte{}, lines[i]...)
			entries = append(entries, e)
			if TurnStart(e) {
				slices.Reverse(entries)
				return entries, nil
			}
		}
		if position == 0 {
			slices.Reverse(entries)
			return entries, nil
		}
	}
}
func calls(turn []transcript.Entry) []transcript.Item {
	var result []transcript.Item
	for _, e := range turn {
		if e.Type != "assistant" || e.IsSidechain {
			continue
		}
		for _, i := range e.Message.Content.Items {
			if i.Type == "tool_use" {
				result = append(result, i)
			}
		}
	}
	return result
}
func succeeded(turn []transcript.Entry) map[string]bool {
	ids := map[string]bool{}
	for _, e := range turn {
		if e.Type != "user" {
			continue
		}
		for _, i := range e.Message.Content.Items {
			if i.Type == "tool_result" && !i.IsError {
				ids[i.ToolUseID] = true
			}
		}
	}
	return ids
}
func assistantTexts(turn []transcript.Entry) []string {
	var result []string
	for _, e := range turn {
		if e.Type != "assistant" || e.IsSidechain {
			continue
		}
		for _, i := range e.Message.Content.Items {
			if i.Type == "text" {
				result = append(result, i.Text)
			}
		}
	}
	return result
}
func backgroundPending(turn []transcript.Entry) bool {
	started, finished, stopped := map[string]bool{}, map[string]bool{}, map[string]bool{}
	taskIDs := map[string]string{}
	ok := succeeded(turn)
	for _, c := range calls(turn) {
		if (c.Name == "Agent" || transcript.Bool(c.Input, "run_in_background")) && ok[c.ID] {
			started[c.ID] = true
		}
	}
	if len(started) == 0 {
		return false
	}
	notice := regexp.MustCompile(`<tool-use-id>(toolu_\w+)</tool-use-id>`)
	task := regexp.MustCompile(`with ID: (\w+)`)
	for _, e := range turn {
		if e.Type == "assistant" {
			for _, i := range e.Message.Content.Items {
				if i.Type == "tool_use" && set("TaskStop", "KillShell", "KillBash")[i.Name] {
					id := transcript.String(i.Input, "task_id")
					if id == "" {
						id = transcript.String(i.Input, "shell_id")
					}
					stopped[id] = true
				}
			}
		} else if e.Type == "user" || e.Type == "attachment" {
			raw := e.Raw
			if raw == nil {
				raw, _ = json.Marshal(e)
			}
			for _, m := range notice.FindAllSubmatch(raw, -1) {
				finished[string(m[1])] = true
			}
			for _, i := range e.Message.Content.Items {
				if i.Type == "tool_result" && started[i.ToolUseID] {
					if m := task.FindSubmatch(i.Content); m != nil {
						taskIDs[i.ToolUseID] = string(m[1])
					}
				}
			}
		}
	}
	for id := range started {
		if !finished[id] && !stopped[taskIDs[id]] {
			return true
		}
	}
	return false
}
func Judge(turn []transcript.Entry, last string) string {
	blocks := 0
	for _, e := range turn {
		if e.Type == "user" && strings.HasPrefix(e.Message.Content.Text(" "), "Stop hook feedback") && strings.Contains(e.Message.Content.Text(" "), marker) {
			blocks++
		}
	}
	if blocks >= 2 {
		return ""
	}
	edited, operated, sent := false, false, false
	ok := succeeded(turn)
	for _, c := range calls(turn) {
		path := transcript.String(c.Input, "file_path")
		switch {
		case editTools[c.Name] && (strings.Contains(path, "/App/Sources/") || strings.HasPrefix(path, "App/Sources/")):
			edited = true
		case c.Name == "Bash":
			command := transcript.String(c.Input, "command")
			edited = edited || edits(command)
			operated = operated || operates(command)
		case c.Name == simulatorTool && simulatorActions[transcript.String(c.Input, "action")]:
			operated = true
		case c.Name == "SendUserFile" && ok[c.ID]:
			var files []string
			if json.Unmarshal(c.Input["files"], &files) == nil {
				for _, file := range files {
					if imageSuffixes[strings.ToLower(filepath.Ext(file))] {
						sent = true
					}
				}
			}
		}
	}
	if (!edited && !operated) || sent {
		return ""
	}
	texts := assistantTexts(turn)
	for _, text := range append([]string{last}, texts...) {
		if recording.MatchString(text) || markdownImage.MatchString(text) {
			return ""
		}
	}
	final := last
	if final == "" && len(texts) > 0 {
		final = texts[len(texts)-1]
	}
	if noImage.MatchString(final) || backgroundPending(turn) {
		return ""
	}
	done := "シミュレーターで画面を操作した"
	if edited {
		done = "App/Sourcesの画面のコードを変えた"
	}
	return "このターンで" + done + "のに、ユーザーに画像を送っていない。" + marker + "。シミュレーターで変えた画面を撮り（Tools/run sim shot '<借りた端末>' --full <ファイル>）、原寸のPNGをSendUserFileで送ってから、報告を書き直す。動きのある変更は録画の絶対パスも書く。画面に出ない変更だった、シミュレーターを使えなかったなど、送れない・送る意味がないときは、報告に「画像なし: <理由>」の行を書いて終える。"
}
func Image(args []string) error {
	if handled, err := tool.SelfTest(args, "guards", "self-test OK"); handled {
		return err
	}
	if len(args) > 0 && args[0] == "--replay" {
		for _, path := range args[1:] {
			entries, err := transcript.Read(path)
			if err != nil {
				return err
			}
			for _, turn := range Turns(entries) {
				verdict := "通す"
				if Judge(turn, "") != "" {
					verdict = "止める"
				}
				text := strings.Join(strings.Fields(turn[0].Message.Content.Text(" ")), " ")
				r := []rune(text)
				fmt.Printf("%s\t%s\t%s\t%s\n", verdict, path, turn[0].Timestamp, string(r[:min(80, len(r))]))
			}
		}
		return nil
	}
	var p Payload
	if err := json.NewDecoder(os.Stdin).Decode(&p); err != nil {
		return err
	}
	if p.TranscriptPath == "" {
		return nil
	}
	turn, err := LastTurn(p.TranscriptPath)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	if reason := Judge(turn, p.Last); reason != "" {
		enc := json.NewEncoder(os.Stdout)
		enc.SetEscapeHTML(false)
		return enc.Encode(struct {
			Decision string `json:"decision"`
			Reason   string `json:"reason"`
		}{"block", reason})
	}
	return nil
}
