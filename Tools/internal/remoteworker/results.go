package remoteworker

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

func (w *worker) prune() {
	for _, item := range []struct {
		name string
		days int
	}{{"logs", 7}, {"results", 7}, {"apps", 1}} {
		entries, err := os.ReadDir(w.base(item.name))
		if err != nil {
			continue
		}
		for _, e := range entries {
			info, err := e.Info()
			if err != nil {
				continue
			}
			if time.Since(info.ModTime()) >= time.Duration(item.days+1)*24*time.Hour {
				_ = os.RemoveAll(w.base(item.name, e.Name()))
			}
		}
	}
}
func (w *worker) saveFailure() error {
	results := w.base("results", w.id)
	output := filepath.Join(results, "remote-output-"+w.id)
	if err := os.MkdirAll(output, 0755); err != nil {
		return err
	}
	if err := run(w.ctx, "cp", w.log, filepath.Join(output, "make.log")); err != nil {
		return err
	}
	entries, err := os.ReadDir(filepath.Join(w.work, "DerivedData/test-logs"))
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	for _, e := range entries {
		info, err := e.Info()
		if err != nil {
			return err
		}
		if e.IsDir() && strings.HasPrefix(e.Name(), "failed-") && info.ModTime().After(w.started) {
			if err := os.Rename(filepath.Join(w.work, "DerivedData/test-logs", e.Name()), filepath.Join(results, e.Name())); err != nil {
				return err
			}
		}
	}
	paths := []string{filepath.Join(w.work, "DerivedData/check-rest.log")}
	checkLogs := filepath.Join(w.work, "DerivedData/check-logs")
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
			return err
		}
	}
	for _, path := range paths {
		info, err := os.Stat(path)
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			return err
		}
		if info.ModTime().After(w.started) {
			if err := run(w.ctx, "cp", path, output+"/"); err != nil {
				return err
			}
		}
	}
	return nil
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
