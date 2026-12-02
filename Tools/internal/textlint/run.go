package textlint

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
	"unicode/utf8"
)

func RunPause(args []string) error  { return run(args, true) }
func RunCoined(args []string) error { return run(args, false) }
func run(args []string, pause bool) error {
	if handled, err := tool.SelfTest(args, "textlint", "self-test OK"); handled {
		return err
	}
	var rules []Rule
	var err error
	if !pause {
		rules, err = LoadRules(tool.Path("Tools/coined-words.json"))
		if err != nil {
			return err
		}
	}
	if !pause && len(args) == 2 && args[0] == "--replies" {
		return PrintReplyRates(args[1], rules)
	}
	commit := ""
	message := false
	if len(args) > 0 && args[0] == "--commit-msg" && pause {
		if len(args) != 2 {
			return tool.ExitCode(2)
		}
		message = true
		args = args[1:]
	}
	if len(args) > 0 && args[0] == "--at" {
		if len(args) < 2 {
			return tool.ExitCode(2)
		}
		commit = args[1]
		args = args[2:]
	}
	if len(args) == 0 {
		patterns := []string{"*.md"}
		if !pause {
			patterns = []string{"*.swift", "*.md", "*.html", "*.tsx", "*.ts", "*.js", "*.css", "*.py", "*.sh", "*.go", "Makefile", "*.yml", "*.yaml", "Config/app-info.json", "Tools/git-hooks/*"}
		}
		cmd := exec.Command("git", append([]string{"ls-files", "-z", "--"}, patterns...)...)
		cmd.Dir = tool.Root()
		data, err := cmd.Output()
		if err != nil {
			return err
		}
		for _, p := range strings.Split(string(data), "\x00") {
			if p == "" || strings.Contains(p, "/Fixtures/") || strings.HasPrefix(p, "Tools/internal/textlint/") {
				continue
			}
			args = append(args, p)
		}
	}
	failed := false
	for _, path := range args {
		full := path
		if !filepath.IsAbs(full) && !message {
			full = tool.Path(path)
		}
		var data []byte
		if commit != "" {
			cmd := exec.Command("git", "show", commit+":"+path)
			cmd.Dir = tool.Root()
			data, err = cmd.Output()
		} else {
			data, err = os.ReadFile(full)
		}
		if err != nil || !utf8.Valid(data) {
			fmt.Fprintf(os.Stderr, "%s: error: 読めない: %v\n", path, err)
			return tool.ExitCode(2)
		}
		text := string(data)
		if message {
			text = CommitMessage(text)
		}
		var hits []Hit
		if pause {
			hits = PauseViolations(text)
		} else {
			hits = CoinedViolations(text, rules)
		}
		for _, h := range hits {
			failed = true
			if pause {
				msg := fmt.Sprintf("「%s」の読点は間を作るだけなので外す。残すなら行にpause-comma: allowと書く", strings.TrimSpace(h.Topic))
				if message {
					fmt.Fprintf(os.Stderr, "commit message:%d: error: %s\n", h.Line, msg)
				} else {
					fmt.Printf("%s:%d:%d: error: %s\n", full, h.Line, h.Column, msg)
				}
			} else {
				fmt.Printf("%s:%d:%d: error: 「%s」は造語。%sと書く (%s)\n", full, h.Line, h.Column, h.Topic, h.Replacement, h.Rule)
			}
		}
	}
	if failed {
		return tool.ExitCode(1)
	}
	return nil
}
