package testwatch

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"slices"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// StallLimit は、出力が続いているかを見られない回で、テストのプロセスが固まったとみなすまでの時間。make checkの中のmake test-coreは、コンパイルを含めて最大で6分かかった。
const StallLimit = 10 * time.Minute

// Stall は、このプロセスから起動された、パッケージのテストを動かすプロセスを見張る。
type Stall struct {
	running []tool.Process
	since   time.Time
}

// Exceeds は、同じテストのプロセスが、limitより長く続いているかを返す。前に見たものが、起動したswift testを失って動き続けていれば止める。
func (s *Stall) Exceeds(limit time.Duration, now time.Time) bool {
	running := testsIn(tool.Descendants(os.Getpid()))
	if !slices.EqualFunc(running, s.running, tool.Process.Same) {
		tool.Kill(alive(slices.DeleteFunc(s.running, func(p tool.Process) bool { return slices.ContainsFunc(running, p.Same) })))
		s.running, s.since = running, now
	}
	return len(running) > 0 && now.Sub(s.since) >= limit
}

// testsIn は、processesのうち、パッケージのテストを動かすものを返す。
func testsIn(processes []tool.Process) []tool.Process {
	return slices.DeleteFunc(processes, func(p tool.Process) bool {
		return p.Name != "swiftpm-testing-helper" && p.Name != "xctest"
	})
}

// alive は、まだ動いているテストのプロセスと、そこから起動されたものを返す。
func alive(tests []tool.Process) []tool.Process {
	var found []tool.Process
	for _, test := range tests {
		// 終わったプロセスのPIDは、ほかのプロセスに使い回される。
		if now, running := tool.FindProcess(test.PID); !running || !now.Same(test) {
			continue
		}
		for _, process := range append([]tool.Process{test}, tool.Descendants(test.PID)...) {
			if !slices.ContainsFunc(found, process.Same) {
				found = append(found, process)
			}
		}
	}
	return found
}

// Stop は、テストを動かすプロセスが残っていれば止める。swift testはこのプロセスを別のプロセスグループで起動するので、swift testが終わっても残ることがある。前に見に行ったあとに起動されて、すぐに親を失ったものは、s.runningにない。
func (s *Stall) Stop() { tool.Kill(alive(append(testsIn(tool.Orphans()), s.running...))) }
func (s *Stall) dumpAndStop(root string, process *os.Process) {
	fmt.Println("::group::固まったテストのプロセス")
	for _, line := range strings.Split(output("ps", "-axo", "pid,ppid,state,%cpu,rss,etime,command"), "\n") {
		if strings.Contains(line, root) && !strings.Contains(line, "grep") {
			fmt.Println(line)
		}
	}
	fmt.Println("::endgroup::")
	for _, test := range alive(s.running) {
		fmt.Printf("::group::sample %d\n", test.PID)
		data, _ := exec.Command("sample", strconv.Itoa(test.PID), "3", "-mayDie").CombinedOutput()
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
	s.Stop()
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
			if stall.Exceeds(limit, time.Now()) {
				fmt.Printf("テストを動かすプロセスが%d秒たっても終わらないので、固まったとみなしてスタックを出します\n", int(limit.Seconds()))
				stall.dumpAndStop(root, cmd.Process)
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
