package checklogged

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/steptime"
	"scia.tools/internal/tool"
	"strings"
	"time"
)

var failure = regexp.MustCompile(`: error: |recorded an issue|failed after|✘ Test`)

func FailureLog(name, path, log string) string {
	lines := strings.Split(strings.TrimSuffix(log, "\n"), "\n")
	result := []string{fmt.Sprintf("==== 落ちた: %s（全文: %s）", name, path)}
	trim := func(s string) string { r := []rune(s); return string(r[:min(len(r), 400)]) }
	count := 0
	for _, line := range lines {
		if failure.MatchString(line) {
			result = append(result, trim(line))
			count++
			if count == 40 {
				break
			}
		}
	}
	result = append(result, "---- 末尾")
	for _, line := range lines[max(0, len(lines)-80):] {
		result = append(result, trim(line))
	}
	result = append(result, "==== ここまで: "+name)
	return strings.Join(result, "\n") + "\n"
}
func Run(args []string) error {
	if len(args) < 3 {
		return fmt.Errorf("使い方: Tools/run check-logged <ログのフォルダー> <対象の名前> <コマンド>...")
	}
	dir, name := args[0], args[1]
	if err := os.MkdirAll(dir, 0755); err != nil {
		return err
	}
	path := filepath.Join(dir, name+".log")
	f, err := os.Create(path)
	if err != nil {
		return err
	}
	cmd := exec.Command(args[2], args[3:]...)
	cmd.Stdout = f
	cmd.Stderr = f
	cmd.Stdin = os.Stdin
	start := time.Now().Unix()
	err = tool.Wait(cmd)
	code := tool.Code(err)
	closeErr := f.Close()
	if closeErr != nil {
		return closeErr
	}
	if recordErr := steptime.Record(name, start, code, time.Now().Unix()); recordErr != nil {
		return recordErr
	}
	if code != 0 {
		data, readErr := os.ReadFile(path)
		if readErr != nil {
			return readErr
		}
		if writeErr := os.WriteFile(filepath.Join(dir, name+".failed"), []byte(FailureLog(name, path, string(data))), 0644); writeErr != nil {
			return writeErr
		}
		return tool.ExitCode(code)
	}
	return nil
}
