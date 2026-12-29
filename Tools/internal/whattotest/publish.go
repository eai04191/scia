package whattotest

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"scia.tools/internal/tool"
)

const variable = "TESTFLIGHT_NOTES"

// gitは元のリポジトリで実行し、ツールとSwiftパッケージはpushしたcommitから取り出したものを使う。
func publish(head string) error {
	remote, err := tool.Output("git", "remote", "get-url", "--push", "origin")
	if err != nil {
		return err
	}
	repo := strings.TrimSpace(string(remote))
	last, err := tool.Output("gh", "run", "list", "--repo", repo, "--workflow", "testflight.yml",
		"--status", "success", "--limit", "1", "--json", "headSha", "--jq", `.[0].headSha // ""`)
	if err != nil {
		return err
	}
	base := strings.TrimSpace(string(last))
	if base == "" || base == head {
		return nil
	}
	// 初回の未登録と、権限不足などで取得できなかった場合を区別する。
	saved, err := tool.Output("gh", "variable", "list", "--repo", repo, "--json", "name,value",
		"--jq", `.[] | select(.name == "`+variable+`") | .value`)
	if err != nil || matches(saved, base, head) {
		return err
	}
	dir, err := os.MkdirTemp("", "what-to-test-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	inputs := filepath.Join(dir, "inputs")
	if err := prepare(base, head, inputs); err != nil {
		return err
	}
	files, err := os.Stat(filepath.Join(inputs, "files.txt"))
	if err != nil || files.Size() == 0 {
		return err
	}
	result, err := generate(inputs, filepath.Join(dir, "notes.json"))
	if err != nil {
		return err
	}
	result.Base, result.Head = base, head
	data, err := json.Marshal(result)
	if err != nil {
		return err
	}
	cmd := exec.Command("gh", "variable", "set", variable, "--repo", repo)
	cmd.Stdin = bytes.NewReader(data)
	cmd.Stderr = os.Stderr
	return tool.Wait(cmd)
}

func generate(inputs, output string) (notes, error) {
	paths, err := tool.Output("swift", "run", "--package-path", tool.Path("Tools", "TestFlightSettings"), "settings-paths")
	if err != nil {
		return notes{}, err
	}
	if err := os.WriteFile(filepath.Join(inputs, "settings-paths.txt"), paths, 0600); err != nil {
		return notes{}, err
	}
	source := tool.Path("Tools", "internal", "whattotest")
	prompt, err := os.ReadFile(filepath.Join(source, "prompt.txt"))
	if err != nil {
		return notes{}, err
	}
	cmd := exec.Command("codex", "exec", "--model", "gpt-6.2-sol", "--effort", "medium",
		"--ignore-user-config", "-c", `forced_login_method="chatgpt"`, "--sandbox", "read-only",
		"--ephemeral", "--skip-git-repo-check", "--output-schema", filepath.Join(source, "schema.json"),
		"--output-last-message", output, "-")
	cmd.Dir = inputs
	cmd.Stdin = bytes.NewReader(prompt)
	cmd.Stderr = os.Stderr
	for _, entry := range cmd.Environ() {
		if !strings.HasPrefix(entry, "CODEX_API_KEY=") && !strings.HasPrefix(entry, "OPENAI_API_KEY=") {
			cmd.Env = append(cmd.Env, entry)
		}
	}
	if err := tool.Wait(cmd); err != nil {
		return notes{}, fmt.Errorf("codex exec: %w", err)
	}
	raw, err := os.ReadFile(output)
	if err != nil {
		return notes{}, err
	}
	return parseNotes(raw)
}
