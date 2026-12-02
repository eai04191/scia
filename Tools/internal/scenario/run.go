package scenario

import (
	"bytes"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"scia.tools/internal/transcript"
	"strings"
	"time"
)

func (r runner) reset() error {
	id, err := deviceID()
	if err != nil {
		return err
	}
	old, _ := os.ReadFile(filepath.Join(r.home, "snapshot/udid"))
	if id == "" || strings.TrimSpace(string(old)) != id {
		if err := r.setup(); err != nil {
			return err
		}
		id, err = deviceID()
		if err != nil {
			return err
		}
	}
	if err := r.restore(); err != nil {
		return err
	}
	if err := boot(id); err != nil {
		return err
	}
	if err := r.softwareKeyboard(id); err != nil {
		return err
	}
	ok, err := r.loggedIn(id)
	if err != nil {
		return err
	}
	if !ok {
		log("ログインした状態で始まらなかったので、Tools/run scenario-setupで揃える")
		if err := r.setup(); err != nil {
			return err
		}
		if err := r.restore(); err != nil {
			return err
		}
		if err := boot(id); err != nil {
			return err
		}
		ok, err = r.loggedIn(id)
		if err != nil {
			return err
		}
		if !ok {
			return fmt.Errorf("scenario: Tools/run scenario-setupのあとも、Sciaがログインした状態で始まらなかった")
		}
	}
	if err := r.reinstall(id); err != nil {
		return err
	}
	log("始められる: %s (%s)", deviceName, id)
	return nil
}
func Reset(args []string) error {
	if len(args) != 1 {
		return fmt.Errorf("使い方: Tools/run scenario-reset <Scia.appのパス>")
	}
	r, err := newRunner(args[0])
	if err != nil {
		return err
	}
	return r.reset()
}

type agentResult struct {
	Result   string  `json:"result"`
	Turns    *int    `json:"num_turns"`
	Duration float64 `json:"duration_ms"`
	IsError  bool    `json:"is_error"`
	Subtype  string  `json:"subtype"`
}

func collectEvents(dir string) error {
	entries, err := transcript.Read(filepath.Join(dir, "events.jsonl"))
	if err != nil {
		return err
	}
	var commands strings.Builder
	var resultJSON []byte
	for _, entry := range entries {
		if entry.Type == "result" {
			resultJSON = bytes.TrimSpace(entry.Raw)
		}
		for _, item := range entry.Message.Content.Items {
			if item.Type == "tool_use" && item.Name == "Bash" {
				commands.WriteString(strings.ReplaceAll(transcript.String(item.Input, "command"), "\n", " ") + "\n")
			}
		}
	}
	if err := os.WriteFile(filepath.Join(dir, "commands.txt"), []byte(commands.String()), 0644); err != nil {
		return err
	}
	if err := os.WriteFile(filepath.Join(dir, "result.json"), resultJSON, 0644); err != nil {
		return err
	}
	var result agentResult
	if err := json.Unmarshal(resultJSON, &result); err != nil {
		return fmt.Errorf("scenario: エージェントの結果を読めない: %w", err)
	}
	if err := os.WriteFile(filepath.Join(dir, "report.md"), []byte(result.Result), 0644); err != nil {
		return err
	}
	turns := "None"
	if result.Turns != nil {
		turns = fmt.Sprint(*result.Turns)
	}
	log("手数 %s、%.0f秒", turns, math.RoundToEven(result.Duration/1000))
	if result.IsError || result.Subtype != "success" {
		return fmt.Errorf("scenario: エージェントがエラーで終わった: %s", result.Subtype)
	}
	return nil
}
func Run(args []string) (err error) {
	if len(args) != 2 {
		return fmt.Errorf("使い方: Tools/run scenario-run <Scia.appのパス> <役>")
	}
	r, err := newRunner(args[0])
	if err != nil {
		return err
	}
	persona := args[1]
	path := filepath.Join(r.dir, "personas", persona+".md")
	if persona == "common" || !exists(path) {
		entries, err := os.ReadDir(filepath.Join(r.dir, "personas"))
		if err != nil {
			return err
		}
		var names []string
		for _, e := range entries {
			name := strings.TrimSuffix(e.Name(), ".md")
			if name != "common" {
				names = append(names, name)
			}
		}
		return fmt.Errorf("scenario: 役がない: %s（personas/にあるもの: %s ）", persona, strings.Join(names, " "))
	}
	if _, err := exec.LookPath("claude"); err != nil {
		return fmt.Errorf("scenario: claude が見つからない")
	}
	if err := r.reset(); err != nil {
		return err
	}
	id, err := deviceID()
	if err != nil {
		return err
	}
	defer func() {
		shutdownErr := shutdown(id)
		if err == nil {
			err = shutdownErr
		}
	}()
	dir := filepath.Join(r.home, "runs", time.Now().Format("20060102-150405")+"-"+persona)
	if err := os.MkdirAll(filepath.Join(dir, "shots"), 0755); err != nil {
		return err
	}
	common, err := os.ReadFile(filepath.Join(r.dir, "personas/common.md"))
	if err != nil {
		return err
	}
	specific, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	prompt := strings.NewReplacer("{{UDID}}", id, "{{SHOTS}}", filepath.Join(dir, "shots")).Replace(string(common)) + "\n" + string(specific)
	if err := os.WriteFile(filepath.Join(dir, "prompt.md"), []byte(prompt), 0644); err != nil {
		return err
	}
	if err := quiet("xcrun", "simctl", "launch", id, bundle); err != nil {
		return err
	}
	log("役「%s」で触らせる: %s", persona, dir)
	events, err := os.Create(filepath.Join(dir, "events.jsonl"))
	if err != nil {
		return err
	}
	cmd := exec.Command("claude", "-p", "--setting-sources", "", "--strict-mcp-config", "--no-session-persistence", "--tools", "Bash", "Read", "--allowedTools", "Bash(axe *)", "Bash(xcrun simctl launch "+id+" net.mizle.scia)", "Read", "--permission-mode", "dontAsk", "--output-format", "stream-json", "--verbose")
	cmd.Dir = dir
	cmd.Stdin = strings.NewReader(prompt)
	cmd.Stdout = events
	cmd.Stderr = os.Stderr
	runErr := tool.Wait(cmd)
	closeErr := events.Close()
	resultErr := collectEvents(dir)
	if resultErr != nil {
		fmt.Fprintln(os.Stderr, resultErr)
	}
	if runErr != nil || closeErr != nil || resultErr != nil {
		return fmt.Errorf("scenario: 最後まで走らなかった。%s を見る", filepath.Join(dir, "result.json"))
	}
	log("報告: %s", filepath.Join(dir, "report.md"))
	return nil
}
