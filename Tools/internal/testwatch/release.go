package testwatch

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/tool"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"
)

func testRoots(root string) []string {
	text := output("pgrep", "-f", `(swiftpm-testing-helper|xctest) .*`+regexp.QuoteMeta(root)+`/Packages/[^ ]*/\.build/`)
	pids := strings.Fields(text)
	sort.Strings(pids)
	return pids
}
func testPIDs(root string) []int {
	set := map[int]bool{}
	for _, pid := range testRoots(root) {
		for _, value := range append([]string{pid}, strings.Fields(output("pgrep", "-P", pid))...) {
			if n, err := strconv.Atoi(value); err == nil {
				set[n] = true
			}
		}
	}
	pids := make([]int, 0, len(set))
	for n := range set {
		pids = append(pids, n)
	}
	sort.Ints(pids)
	return pids
}

// Stall は、パッケージのテストを動かすプロセスが固まったかを見る。
type Stall struct {
	running string
	since   time.Time
}

// Exceeds は、rootのパッケージのテストを動かすプロセスが、limitより長く続いているかを返す。
func (s *Stall) Exceeds(limit time.Duration, root string, now time.Time) bool {
	running := strings.Join(testRoots(root), " ")
	if running != s.running {
		s.running, s.since = running, now
	}
	return running != "" && now.Sub(s.since) >= limit
}

// StopTests は、rootのパッケージのテストを動かすプロセスを止める。swift testはこのプロセスを別のプロセスグループで起動するので、swift testを止めても残る。
func StopTests(root string) {
	for _, pid := range testPIDs(root) {
		_ = syscall.Kill(pid, syscall.SIGKILL)
	}
}
func dumpAndStop(root string, process *os.Process) {
	fmt.Println("::group::固まったテストのプロセス")
	for _, line := range strings.Split(output("ps", "-axo", "pid,ppid,state,%cpu,rss,etime,command"), "\n") {
		if strings.Contains(line, root) && !strings.Contains(line, "grep") {
			fmt.Println(line)
		}
	}
	fmt.Println("::endgroup::")
	for _, pid := range testPIDs(root) {
		fmt.Printf("::group::sample %d\n", pid)
		data, _ := exec.Command("sample", strconv.Itoa(pid), "3", "-mayDie").CombinedOutput()
		inside := false
		for _, line := range strings.Split(strings.TrimSuffix(string(data), "\n"), "\n") {
			if strings.HasPrefix(line, "Call graph:") {
				inside = true
			}
			if inside {
				fmt.Println(line)
			}
			if strings.HasPrefix(line, "Total number in stack") {
				inside = false
			}
		}
		fmt.Println("::endgroup::")
	}
	StopTests(root)
	_ = process.Signal(syscall.SIGTERM)
}
func mediaLog(log string, started time.Time) error {
	f, err := os.Create(log + ".media-system.log")
	if err != nil {
		return err
	}
	defer f.Close()
	cmd := exec.Command("log", "show", "--start", started.Format("2006-01-02 15:04:05"), "--info", "--style", "compact", "--predicate", `subsystem BEGINSWITH "com.apple.videotoolbox" OR subsystem BEGINSWITH "com.apple.coremedia" OR subsystem BEGINSWITH "com.apple.mediatoolbox" OR process BEGINSWITH "VTDecoderXPCService" OR process BEGINSWITH "VTEncoderXPCService"`)
	cmd.Stdout = f
	cmd.Stderr = f
	err = cmd.Run()
	fmt.Printf("動画のデコードとエンコードのシステムログを保存しました: %s.media-system.log\n", filepath.Base(log))
	return err
}
func copyCrashReports(log, root string) error {
	// CrashMarkTestsの子のレポートが先に現れるため、最初の1件で待ちを打ち切らない。
	time.Sleep(time.Minute)
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	marker, err := os.Stat(log + ".environment.txt")
	if err != nil {
		return err
	}
	paths, err := filepath.Glob(filepath.Join(home, "Library/Logs/DiagnosticReports/*.ips"))
	if err != nil {
		return err
	}
	found := false
	for _, path := range paths {
		name := filepath.Base(path)
		if !strings.HasPrefix(name, "swiftpm-testing-helper") && !strings.HasPrefix(name, "xctest") && !strings.Contains(name, "Tests") {
			continue
		}
		info, err := os.Stat(path)
		if err != nil {
			return err
		}
		if !info.ModTime().After(marker.ModTime()) {
			continue
		}
		found = true
		if err := tool.Run("cp", path, filepath.Join(root, "DerivedData/test-logs")+"/"); err != nil {
			return err
		}
		fmt.Printf("クラッシュレポートを保存しました: %s\n", name)
	}
	if !found {
		fmt.Println("テストのプロセスが落ちましたが、クラッシュレポートは見つかりませんでした")
	}
	return nil
}
func Release(args []string) error {
	if len(args) == 0 {
		return fmt.Errorf("使い方: Tools/run watch-release-test <コマンド> [引数...]")
	}
	limit, err := positiveSeconds("TEST_RUN_LIMIT", 60)
	if err != nil {
		return err
	}
	root := tool.Root()
	dir := filepath.Join(root, "DerivedData/test-logs")
	if err := os.MkdirAll(dir, 0755); err != nil {
		return err
	}
	log, err := os.CreateTemp(dir, "release.log.")
	if err != nil {
		return err
	}
	defer log.Close()
	environment := output("sw_vers") + "\n" + output("xcodebuild", "-version") + "\n" + output("uname", "-m") + "\n"
	if err := os.WriteFile(log.Name()+".environment.txt", []byte(environment), 0644); err != nil {
		return err
	}
	started := time.Now()
	cmd := exec.Command(args[0], args[1:]...)
	cmd.Stdout = log
	cmd.Stderr = log
	if err := cmd.Start(); err != nil {
		return err
	}
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	reader, err := os.Open(log.Name())
	if err != nil {
		cmd.Process.Kill()
		<-done
		return err
	}
	defer reader.Close()
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()
	outputTicker := time.NewTicker(time.Second)
	defer outputTicker.Stop()
	stall := Stall{}
	code := 0
loop:
	for {
		select {
		case <-outputTicker.C:
			_, _ = io.Copy(os.Stdout, reader)
		case err := <-done:
			code = tool.Code(err)
			break loop
		case <-ticker.C:
			_, _ = io.Copy(os.Stdout, reader)
			if stall.Exceeds(limit, root, time.Now()) {
				fmt.Printf("テストを動かすプロセスが%d秒たっても終わらないので、固まったとみなしてスタックを出します\n", int(limit.Seconds()))
				dumpAndStop(root, cmd.Process)
				<-done
				code = 124
				break loop
			}
		}
	}
	_, _ = io.Copy(os.Stdout, reader)
	data, err := os.ReadFile(log.Name())
	if err != nil {
		return err
	}
	if strings.Contains(string(data), "exited with unexpected signal") {
		if err := copyCrashReports(log.Name(), root); err != nil {
			fmt.Fprintln(os.Stderr, err)
		}
	}
	if code != 0 {
		_ = mediaLog(log.Name(), started)
	}
	return tool.ExitCode(code)
}
