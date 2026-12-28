package remoteworker

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"scia.tools/internal/corereport"
	"scia.tools/internal/remotejob"
	"strings"
)

// saveFailure は、落ちた回の記録を、手元が受け取りに来るまで残す。残したものがあったかを返す。
func (w *worker) saveFailure() (bool, error) {
	results := w.base("results", w.request.ID)
	entries, err := os.ReadDir(filepath.Join(w.copy.root, "DerivedData/test-logs"))
	if err != nil && !os.IsNotExist(err) {
		return false, err
	}
	for _, e := range entries {
		info, err := e.Info()
		if err != nil {
			return false, err
		}
		if e.IsDir() && strings.HasPrefix(e.Name(), "failed-") && info.ModTime().After(w.started) {
			if err := os.MkdirAll(results, 0755); err != nil {
				return false, err
			}
			if err := os.Rename(filepath.Join(w.copy.root, "DerivedData/test-logs", e.Name()), filepath.Join(results, e.Name())); err != nil {
				return false, err
			}
		}
	}
	// 走りながら返した出力は、手元に全部届いている。
	if w.request.Report == remotejob.ReportStream {
		return exists(results), nil
	}
	output := filepath.Join(results, "remote-output-"+w.request.ID)
	if err := os.MkdirAll(output, 0755); err != nil {
		return false, err
	}
	if err := run(w.ctx, "cp", w.log, filepath.Join(output, "make.log")); err != nil {
		return false, err
	}
	paths := []string{filepath.Join(w.copy.root, "DerivedData/check-rest.log")}
	checkLogs := filepath.Join(w.copy.root, "DerivedData/check-logs")
	if exists(checkLogs) {
		if err := filepath.WalkDir(checkLogs, func(path string, e os.DirEntry, err error) error {
			if err != nil {
				return err
			}
			if !e.IsDir() {
				paths = append(paths, path)
			}
			return nil
		}); err != nil {
			return false, err
		}
	}
	for _, path := range paths {
		info, err := os.Stat(path)
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			return false, err
		}
		if info.ModTime().After(w.started) {
			if err := run(w.ctx, "cp", path, output+"/"); err != nil {
				return false, err
			}
		}
	}
	return true, nil
}

// printCore は、SciaCoreのテストの出力を読みやすくして出し、返す終了コードを決める。
func (w *worker) printCore(code int) (int, error) {
	data, err := os.ReadFile(w.log)
	if err != nil {
		return code, err
	}
	report, code := corereport.Read(string(data), w.copy.root, code)
	fmt.Print(report)
	return code, nil
}

var summaryLine = regexp.MustCompile(`: error: |\*\*\*|✘ Test|Test run with`)

func (w *worker) printLog() error {
	data, err := os.ReadFile(w.log)
	if err != nil {
		return err
	}
	var selected []string
	lines := strings.Split(strings.TrimSuffix(string(data), "\n"), "\n")
	for _, line := range lines {
		if summaryLine.MatchString(line) {
			selected = append(selected, line)
		}
	}
	for _, line := range selected[max(0, len(selected)-30):] {
		r := []rune(line)
		fmt.Println(string(r[:min(240, len(r))]))
	}
	section := false
	for _, line := range lines {
		if strings.HasPrefix(line, "==== 落ちた: ") {
			section = true
		}
		if section {
			fmt.Println(line)
		}
		if strings.HasPrefix(line, "==== ここまで: ") {
			section = false
		}
	}
	return nil
}
