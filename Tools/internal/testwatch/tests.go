package testwatch

import (
	"context"
	"crypto/sha1"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"
)

var startLine = regexp.MustCompile(`◇ Test ([^ ]+)`)
var endLine = regexp.MustCompile(`(?:✔|✘|━) Test ([^ ]+).* (?:passed|failed) after `)

// RunningTests は、swift testの出力で、始まったまま終わっていないテストの名前を返す。
func RunningTests(log string) []string {
	running := map[string]bool{}
	for _, line := range strings.Split(log, "\n") {
		if m := startLine.FindStringSubmatch(line); m != nil && m[1] != "case" && m[1] != "run" {
			running[m[1]] = true
		}
		if m := endLine.FindStringSubmatch(line); m != nil {
			delete(running, m[1])
		}
	}
	names := make([]string, 0, len(running))
	for name := range running {
		names = append(names, name)
	}
	sort.Strings(names)
	return names
}
func output(name string, args ...string) string {
	data, _ := exec.Command(name, args...).Output()
	return strings.TrimSpace(string(data))
}
func processCount(name string) int {
	text := output("pgrep", "-x", name)
	return len(strings.Fields(text))
}
func xctestPID(sim string) string {
	data := output("xcrun", "simctl", "list", "devices")
	re := regexp.MustCompile(`\(([0-9A-F-]{36})\)`)
	udid := ""
	for _, line := range strings.Split(data, "\n") {
		if strings.Contains(line, sim+" (") {
			if m := re.FindStringSubmatch(line); m != nil {
				udid = m[1]
			}
			break
		}
	}
	if udid == "" {
		return ""
	}
	launchd := strings.Fields(output("pgrep", "-f", "launchd_sim .*"+udid))
	if len(launchd) == 0 {
		return ""
	}
	pids := strings.Fields(output("pgrep", "-x", "-P", launchd[0], "xctest"))
	if len(pids) == 0 {
		return ""
	}
	return pids[len(pids)-1]
}
func positiveSeconds(name string, defaultValue int) (time.Duration, error) {
	value := os.Getenv(name)
	if value == "" {
		return time.Duration(defaultValue) * time.Second, nil
	}
	n, err := strconv.Atoi(value)
	if err != nil || n < 0 {
		return 0, fmt.Errorf("invalid %s: %q", name, value)
	}
	return time.Duration(n) * time.Second, nil
}
func appendFile(path, text string) error {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0644)
	if err != nil {
		return err
	}
	_, err = f.WriteString(text)
	closeErr := f.Close()
	if err != nil {
		return err
	}
	return closeErr
}
func sampleSlow(log, out, sim string, slow time.Duration, seen map[string]time.Time, now time.Time) error {
	data, err := os.ReadFile(log)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	for _, name := range RunningTests(string(data)) {
		first, ok := seen[name]
		if !ok {
			seen[name] = now
			if err := appendFile(filepath.Join(out, ".started"), fmt.Sprintf("%d %s\n", now.Unix(), name)); err != nil {
				return err
			}
			continue
		}
		safe := strings.Map(func(r rune) rune {
			if r >= 'A' && r <= 'Z' || r >= 'a' && r <= 'z' || r >= '0' && r <= '9' || r == '_' {
				return r
			}
			return '_'
		}, name)
		hash := fmt.Sprintf("%x", sha1.Sum([]byte(name)))[:8]
		file := filepath.Join(out, safe+"-"+hash+".sample.txt")
		if now.Sub(first) < slow {
			continue
		}
		if _, err := os.Stat(file); err == nil {
			continue
		} else if !os.IsNotExist(err) {
			return err
		}
		pid := xctestPID(sim)
		if pid == "" {
			continue
		}
		// 途中のスタックを書き終えてから終了し、呼び出し元が完成したファイルをコピーできるようにする。
		if exec.Command("sample", pid, "3", "-file", file).Run() == nil {
			if err := appendFile(file, "test: "+name+"\n"); err != nil {
				return err
			}
		}
	}
	return nil
}
func Tests(args []string) error {
	if len(args) != 3 {
		return fmt.Errorf("使い方: Tools/run watch-tests <SciaCoreTestsの出力のファイル> <書き出すフォルダー> <端末の名前>")
	}
	slow, err := positiveSeconds("WATCH_SLOW_SECONDS", 30)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(args[1], 0755); err != nil {
		return err
	}
	if err := os.WriteFile(filepath.Join(args[1], ".started"), nil, 0644); err != nil {
		return err
	}
	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGTERM)
	defer cancel()
	seen := map[string]time.Time{}
	for {
		now := time.Now()
		line := fmt.Sprintf("%s %s xcodebuild=%d swift-frontend=%d\n", now.Format("2006-01-02 15:04:05"), output("sysctl", "-n", "vm.loadavg"), processCount("xcodebuild"), processCount("swift-frontend"))
		if err := appendFile(filepath.Join(args[1], "load.log"), line); err != nil {
			return err
		}
		if err := sampleSlow(args[0], args[1], args[2], slow, seen, now); err != nil {
			return err
		}
		timer := time.NewTimer(5 * time.Second)
		select {
		case <-ctx.Done():
			timer.Stop()
			return nil
		case <-timer.C:
		}
	}
}
